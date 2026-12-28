/// What an answer contains. Word positions count from the start of the current turn.
public struct Analysis: Codable, Sendable, Equatable {
    public struct FoundError: Codable, Sendable, Equatable {
        public var id: String
        public var wordEnd: Int
        /// The clause with the error is finished. German negates late: "Nitro bekommt er nicht".
        public var clauseEnded: Bool
        public init(id: String, wordEnd: Int, clauseEnded: Bool) { self.id = id; self.wordEnd = wordEnd; self.clauseEnded = clauseEnded }
    }
    public var points: [String]
    public var errors: [FoundError]
    public var hasThesis: Bool
    public var wordCount: Int
    /// Word position of the last expected point, 0 if none.
    public var lastHit: Int
    public init(points: [String], errors: [FoundError], hasThesis: Bool, wordCount: Int, lastHit: Int) {
        self.points = points; self.errors = errors; self.hasThesis = hasThesis; self.wordCount = wordCount; self.lastHit = lastHit
    }
}

/// The replaceable half: turns words into findings. It never decides when the examiner speaks.
/// Implementations must not invent ids that are not in the question; the engine ignores those.
public protocol AnswerUnderstanding: Sendable {
    var name: String { get }
    func analyze(question: Question, text: String) async throws -> Analysis
}

/// The stand-in from the web prototype: word stems from the case file, no model.
public struct KeywordUnderstanding: AnswerUnderstanding {
    public let name = "Stichwortsuche, kein KI-Modell"
    public init() {}
    public func analyze(question: Question, text: String) async throws -> Analysis { analyzeNow(question: question, text: text) }

    public func analyzeNow(question: Question, text: String) -> Analysis {
        analyzeWords(question: question, text: Tokens(text), pointText: Tokens(text))
    }
}

/// Keyword search plus a synonym list, light German stemming and compound parts.
/// Synonyms only help to find expected points. Errors and the missing thesis keep the strict search,
/// so a loose synonym can never make the examiner interrupt somebody.
public struct ConceptUnderstanding: AnswerUnderstanding {
    public let name = "Stichwortsuche mit Synonymgruppen, kein KI-Modell"
    public let lexicon: Lexicon
    public init(lexicon: Lexicon) { self.lexicon = lexicon }
    public func analyze(question: Question, text: String) async throws -> Analysis { analyzeNow(question: question, text: text) }

    public func analyzeNow(question: Question, text: String) -> Analysis {
        let plain = Tokens(text)
        return analyzeWords(question: question, text: plain, pointText: lexicon.annotate(plain))
    }
}

func analyzeWords(question: Question, text: Tokens, pointText: Tokens) -> Analysis {
    var points: [String] = [], errors: [Analysis.FoundError] = [], lastHit = 0
    for p in question.punkte {
        if let end = firstMatch(p.muster, in: pointText, strict: false, ignoreNegation: p.negEgal ?? false) {
            points.append(p.id); lastHit = max(lastHit, end + 1)
        }
    }
    for e in question.fehler {
        guard let end = firstMatch(e.muster, in: text, strict: true) else { continue }
        let after = text.words.dropFirst(end + 1).prefix(8)
        if after.contains(where: { GermanCue.correction.contains($0) }) { continue }
        errors.append(.init(id: e.id, wordEnd: end + 1, clauseEnded: text.breaks[end...].contains(true)))
    }
    let thesis = question.obersatz.map { firstMatch($0.muster, in: text, strict: false) != nil } ?? true
    return Analysis(points: points, errors: errors, hasThesis: thesis, wordCount: text.words.count, lastHit: lastHit)
}
