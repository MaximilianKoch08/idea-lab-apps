import Foundation

/// The make-or-break test: six correct answers in own words (18 points), plus wrong answers in which nothing may be found.
public struct OwnWordsTrial: Sendable {
    public struct Item: Sendable, Identifiable {
        public let id, topic: String
        public let question: Question
        public let text: String
        public let expected: Set<String>
        /// Wrong answers from the two confident wrong candidates. `expected` is then what the keywords credit.
        public let isControl: Bool
    }
    public struct Row: Sendable, Identifiable {
        public let item: Item
        public let hits: [PointSheet.Checked.Hit]
        public let missed: [ExpectedPoint]
        /// Points nobody expected here. In a control answer that means: a wrong answer got credit. Read these yourself.
        public let extra: [PointSheet.Checked.Hit]
        public let rejected: [ClaimedPoint]
        public let seconds: TimeInterval
        public let error: String?
        public var id: String { item.id }
    }

    public static let needed = 14, total = 18
    public let items: [Item]

    public init() throws {
        struct File: Decodable { struct A: Decodable { let id, fall, frage, text: String; let soll: [String] }; let antworten: [A] }
        var items: [Item] = []
        for a in try JSONDecoder().decode(File.self, from: Library.data("umschreibungen-neu")).antworten {
            guard let q = try Library.examCase(a.fall).question(a.frage) else { continue }
            items.append(.init(id: a.id, topic: q.thema, question: q, text: a.text, expected: Set(a.soll), isControl: false))
        }
        for (candidate, id) in [("j-falsch", "zivilrecht-lastenrad"), ("m-falsch", "m3-brustschmerz")] {
            let answers = try Library.answers(candidate: candidate)
            for q in try Library.examCase(id).fragen {
                guard let text = answers[q.id]?.first else { continue }
                let found = SpokenUnderstanding().analyze(question: q, text: text).points
                items.append(.init(id: candidate + "-" + q.id, topic: q.thema, question: q, text: text, expected: Set(found), isControl: true))
            }
        }
        self.items = items
    }

    /// Without a finder: what the keyword search alone gets.
    public func run(_ item: Item, finder: (any PointFinder)?, timeout: TimeInterval = 30) async -> Row {
        let sheet = PointSheet(question: item.question, answer: item.text), start = Date()
        var checked = PointSheet.Checked(), error: String?
        if let finder {
            do { checked = sheet.check(try await within(timeout) { try await finder.claims(sheet) }) }
            catch let e { error = String(describing: e) }
        }
        let seconds = Date().timeIntervalSince(start)
        for id in SpokenUnderstanding().analyze(question: item.question, text: item.text).points where !checked.accepted.contains(where: { $0.id == id }) {
            checked.accepted.append(.init(id: id, quote: "Stichwort", wordEnd: 0))
        }
        let found = Set(checked.accepted.map(\.id))
        return Row(item: item, hits: checked.accepted.filter { item.expected.contains($0.id) }, missed: item.question.punkte.filter { item.expected.subtracting(found).contains($0.id) },
                   extra: checked.accepted.filter { !item.expected.contains($0.id) }, rejected: checked.rejected, seconds: seconds, error: error)
    }

    public struct Summary: Sendable, Equatable {
        public let hits, wrongCredits, extras, rejected, errors: Int
        public let slowest: TimeInterval
        public var passed: Bool { hits >= OwnWordsTrial.needed && wrongCredits == 0 && errors == 0 }
    }
    public static func summary(_ rows: [Row]) -> Summary {
        let own = rows.filter { !$0.item.isControl }, control = rows.filter(\.item.isControl)
        return Summary(hits: own.map(\.hits.count).reduce(0, +), wrongCredits: control.map(\.extra.count).reduce(0, +), extras: own.map(\.extra.count).reduce(0, +),
                       rejected: rows.map(\.rejected.count).reduce(0, +), errors: rows.filter { $0.error != nil }.count, slowest: rows.map(\.seconds).max() ?? 0)
    }

    public static func report(_ rows: [Row], device: String) -> String {
        let s = summary(rows)
        var out = ["Prüfer-Duplex, own-words test, \(device)", "Found \(s.hits) of \(total) (needed \(needed)). Wrong answers credited: \(s.wrongCredits). Rejected quotes: \(s.rejected). Errors: \(s.errors). Slowest: \(String(format: "%.1f", s.slowest)) s"]
        for r in rows {
            out.append("\n[\(r.id)] \(r.item.topic), \(String(format: "%.1f", r.seconds)) s" + (r.error.map { "\nERROR \($0)" } ?? ""))
            out += r.hits.map { "+ \($0.id): \($0.quote)" } + r.missed.map { "- missed \($0.id): \($0.text)" }
            out += r.extra.map { "! extra \($0.id): \($0.quote)" } + r.rejected.map { "x quote not in answer, point \($0.number): \($0.quote)" }
        }
        return out.joined(separator: "\n")
    }
}
