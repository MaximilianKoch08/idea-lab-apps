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
        public struct Hit: Sendable, Equatable { public let id, quote: String; public let wordEnd: Int }
        public var accepted: [Hit] = []
        public var rejected: [ClaimedPoint] = []
    }

    /// Keeps a claim only if its quote really is in the answer, word for word and at least two words long.
    /// A one-word answer may be quoted whole.
    public func check(_ claims: [ClaimedPoint]) -> Checked {
        let said = Tokens(answer).words
        var out = Checked()
        for c in claims {
            let quote = Tokens(c.quote).words
            guard points.indices.contains(c.number - 1), quote.count >= min(2, max(1, said.count)), quote.count <= said.count,
                  let at = (0...(said.count - quote.count)).first(where: { Array(said[$0..<($0 + quote.count)]) == quote })
            else { out.rejected.append(c); continue }
            let id = points[c.number - 1].id
            if !out.accepted.contains(where: { $0.id == id }) { out.accepted.append(.init(id: id, quote: c.quote, wordEnd: at + quote.count)) }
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
