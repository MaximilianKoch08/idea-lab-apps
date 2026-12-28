/// What an answer contains. Word positions count from the start of the current turn.
public struct Analysis: Codable, Sendable, Equatable {
    public struct FoundError: Codable, Sendable, Equatable {
        public var id: String
        public var wordEnd: Int
        /// The clause with the error is finished. German negates late: "Nitro bekommt er nicht".
        public var clauseEnded: Bool
        /// The sentence can still turn into the opposite. Nobody is cut off for it yet; it counts once the answer is over.
        public var held = false
        public init(id: String, wordEnd: Int, clauseEnded: Bool, held: Bool = false) { self.id = id; self.wordEnd = wordEnd; self.clauseEnded = clauseEnded; self.held = held }
    }
    public var points: [String]
    public var errors: [FoundError]
    public var hasThesis: Bool
    /// Errors of this question that the answer rejects or takes back.
    public var retracted: [String] = []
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
    var points: [String] = [], errors: [Analysis.FoundError] = [], lastHit = 0, retracted: [String] = []
    let takesBack = ErrorMention.isRetraction(text)
    for p in question.punkte {
        if let end = firstMatch(p.muster, in: pointText, strict: false, ignoreNegation: p.negEgal ?? false) {
            points.append(p.id); lastHit = max(lastHit, end + 1)
        }
    }
    for e in question.fehler {
        guard let m = ErrorMention.find(e, in: text) else {
            if takesBack || ErrorMention.isRefused(e, in: text) { retracted.append(e.id) }
            continue
        }
        // Punctuation after the very last word means nothing: recognisers end every partial with a full stop.
        errors.append(.init(id: e.id, wordEnd: m.end + 1, clauseEnded: text.breaks[m.end...].dropLast().contains(true), held: m.held))
    }
    let thesis = question.obersatz.map { firstMatch($0.muster, in: text, strict: false) != nil } ?? true
    var a = Analysis(points: points, errors: errors, hasThesis: thesis, wordCount: text.words.count, lastHit: lastHit)
    a.retracted = retracted
    return a
}
