import Foundation

/// A model's claim that the answer covers an expected point. `number` is the point's position in the prompt, from 1.
public struct ClaimedPoint: Sendable, Equatable {
    public var number: Int
    public var quote: String
    public init(number: Int, quote: String) { self.number = number; self.quote = quote }
}

/// The only thing a language model does here: say which expected points an answer covers, and quote the place.
/// It sees no grade, decides nothing and never writes what the examiner says.
public protocol PointFinder: Sendable {
    func claims(_ sheet: PointSheet) async throws -> [ClaimedPoint]
    /// Second reading, without the list of expectations: does each sentence say what its expectation says? Same order as asked.
    func supports(_ pairs: [SupportCheck]) async throws -> [Bool]
    /// Did the candidate really advocate this error, or reject, qualify or only mention it?
    func advocates(_ check: ErrorCheck) async throws -> Bool
}

/// A claimed point whose quote shares no word with the expectation. Own words look exactly like this, and so does nonsense.
public struct SupportCheck: Sendable, Equatable {
    public let expectation, sentence: String
    public static let instructions = """
    Du vergleichst Sätze aus einer mündlichen Prüfung. Zu jedem Paar: Sagt der Satz des Prüflings inhaltlich das, was die Erwartung verlangt?
    Andere Wörter sind in Ordnung, eine andere Aussage nicht. Wer nur das Thema oder eine Person nennt, erfüllt die Erwartung nicht. Im Zweifel: nein.
    """
    public static func prompt(_ pairs: [SupportCheck]) -> String {
        pairs.enumerated().map { "Paar \($0.offset + 1)\nErwartung: \($0.element.expectation)\nSatz: \($0.element.sentence)" }.joined(separator: "\n\n")
    }
}

public struct ErrorCheck: Sendable, Equatable {
    public let question, error, answer: String
    public static let instructions = """
    Du liest eine Antwort aus einer mündlichen Prüfung. Ein Suchprogramm meint, darin einen Fehler gefunden zu haben. Prüfe, ob der Prüfling diesen Fehler wirklich vertritt.
    Ja: Er sagt es als eigene Meinung oder will es so tun.
    Nein: Er lehnt es ab, warnt davor, nennt es nur als frühere Regel oder als Grundsatz mit Ausnahme, oder nimmt es im selben Atemzug zurück.
    Die Antwort kann mitten im Satz abbrechen.
    """
    public var prompt: String { "Frage: \(question)\n\nMöglicher Fehler: \(error)\n\nAntwort des Prüflings:\n\(answer)" }
}

/// Everything the model gets for one answer.
public struct PointSheet: Sendable {
    public let question: Question
    public let points: [ExpectedPoint]
    /// Already in matching form; quotes are checked against this text.
    public let answer: String

    public init(question: Question, points: [ExpectedPoint]? = nil, answer: String) {
        self.question = question; self.points = points ?? question.punkte; self.answer = SpokenForm.forMatching(answer)
    }

    public static let instructions = """
    Du liest die Antwort eines Prüflings in einer mündlichen Prüfung. Prüfe jede nummerierte Erwartung einzeln: Sagt die Antwort dasselbe?
    Regeln:
    - Es zählt der Inhalt, nicht das Fachwort. Alltagssprache reicht. Ein Paragraf darf fehlen, wenn die Antwort beschreibt, was er regelt.
    - Belege jede erfüllte Erwartung mit einem Zitat: zwei bis zwölf aufeinanderfolgende Wörter, genau so, wie sie in der Antwort stehen.
    - Sagt die Antwort nichts dazu oder das Gegenteil, ist die Erwartung nicht erfüllt und das Zitat bleibt leer.
    - Ergänze nichts aus deinem eigenen Wissen. Im Zweifel: nicht erfüllt.
    """

    public var prompt: String {
        """
        Frage: \(question.frage)

        Erwartungen:
        \(points.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n"))

        Antwort des Prüflings:
        \(answer)
        """
    }

    public struct Checked: Sendable, Equatable {
        public struct Hit: Sendable, Equatable { public let id, quote: String; public let wordEnd: Int; public var sharesWords = true }
        public var accepted: [Hit] = []
        public var rejected: [ClaimedPoint] = []
    }

    /// Reads an answer: claims, then the quote check here, then a second look at the quotes this check cannot judge.
    public func read(with finder: any PointFinder) async throws -> Checked {
        var out = check(try await finder.claims(self))
        let doubtful = out.accepted.filter { !$0.sharesWords }
        guard !doubtful.isEmpty else { return out }
        let verdicts = try await finder.supports(doubtful.map { h in .init(expectation: points.first { $0.id == h.id }!.text, sentence: sentence(around: h)) })
        for (i, h) in doubtful.enumerated() where !(verdicts.indices.contains(i) && verdicts[i]) {
            out.accepted.removeAll { $0.id == h.id }
            out.rejected.append(.init(number: points.firstIndex { $0.id == h.id }! + 1, quote: h.quote))
        }
        return out
    }

    /// The quote with up to eight words on both sides, so that a "not" next to it is seen.
    private func sentence(around h: Checked.Hit) -> String {
        let w = answer.split(whereSeparator: \.isWhitespace).map(String.init), n = Tokens(h.quote).words.count
        return w.isEmpty ? h.quote : w[max(0, min(w.count - 1, h.wordEnd - n - 8))..<min(w.count, h.wordEnd + 8)].joined(separator: " ")
    }

    /// Words that carry no answer: grammar, talk around it, and the people in the case.
    private static let empty: Set = Set("""
    also aber als am an auch auf aus bei beim bin bis bisschen da dann das dass davon dazu dem den denke denn der des die dies diese dieser doch durch eben ein eine einem einen einer eines \
    er erst erstmal es etwas eventuell fall frau fuer gibt glaube habe haben haette halt hat herr hier ich ihm ihn ihr ihre ihren ihm im in irgendwie ist ja jetzt kann kern kommt koennte laesst machen man mal meine meinen mit mich mir moment \
    muesste muss na naja noch nun nur ob oder patient sage sagen schon sehr sein seine sich sie sind so soll sollte sollten und uns vielleicht vogt vom von vor war waere was weil wenn wer wie wir wird wohl wuerde zu zum zur \
    natuerlich eigentlich frage antwort mann nicht kein keine
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func related(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Lexicon.stem(a), y = Lexicon.stem(b)
        return x.count >= 4 && y.count >= 4 && (x == y || (min(x.count, y.count) >= 5 && (x.hasPrefix(y) || y.hasPrefix(x))))
    }

    /// Keeps a claim only if its quote is in the answer word for word, two words or longer (a one-word answer may be quoted whole),
    /// and says something: at least one word that is not grammar, a name or repeated from the question.
    /// One short quote as proof for three or more points is a model repeating itself.
    /// Whether it says the right thing is only clear when it shares a word with the expectation; `sharesWords` tells `read` what to ask again.
    public func check(_ claims: [ClaimedPoint]) -> Checked {
        let said = Tokens(answer).words, asked = Tokens(question.frage).words
        var out = Checked()
        let uses = Dictionary(grouping: claims) { Tokens($0.quote).words }.mapValues { Set($0.map(\.number)).count }
        for c in claims {
            let quote = Tokens(c.quote).words
            guard points.indices.contains(c.number - 1), quote.count >= min(2, max(1, said.count)), quote.count <= said.count,
                  let at = (0...(said.count - quote.count)).first(where: { Array(said[$0..<($0 + quote.count)]) == quote })
            else { out.rejected.append(c); continue }
            let point = points[c.number - 1], wanted = (Tokens(point.text).words + point.muster.flatMap { Pattern($0).parts.flatMap { $0 } }).filter { !Self.empty.contains($0) }
            let content = quote.filter { !Self.empty.contains($0) }
            let shares = content.contains { w in wanted.contains { Self.related(w, $0) } }
            guard shares || (content.contains(where: { w in !asked.contains { Self.related(w, $0) } }) && !(quote.count <= 12 && uses[quote]! >= 3)) else { out.rejected.append(c); continue }
            if !out.accepted.contains(where: { $0.id == point.id }) { out.accepted.append(.init(id: point.id, quote: c.quote, wordEnd: at + quote.count, sharesWords: shares)) }
        }
        return out
    }
}

public struct TookTooLong: Error { public init() {} }

/// First of the two: the work or the clock. Does not wait for work that ignores cancellation.
func within<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let (stream, out) = AsyncStream<Result<T, any Error>>.makeStream()
    let job = Task { do { out.yield(.success(try await work())) } catch { out.yield(.failure(error)) } }
    let clock = Task { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); out.yield(.failure(TookTooLong())) }
    defer { job.cancel(); clock.cancel() }
    for await r in stream { return try r.get() }
    throw CancellationError()
}
