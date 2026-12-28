import Foundation

public struct Grade: Codable, Sendable, Equatable {
    public let value: Int
    public let label, level: String
    public let passed: Bool
}

public struct WeakSpot: Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case dangerous = "gefährlich", wrongNorm = "falsche Norm", wrong = "falsch", missing = "fehlt"
        case onlyWithHelp = "erst auf Nachfrage", rambling = "abgeschweift", noThesis = "kein Obersatz"
    }
    public let kind: Kind
    public let topic, text: String
    public let sources: [String]
    public let rank: Double
}

public struct ExamResult: Codable, Sendable {
    public struct Sheet: Codable, Sendable {
        public let questionID, topic: String
        public let share: Double
        public let named, withHelp, missing: [String]
        public let modelAnswer: String
        public let sources: [String]
    }
    public let grade: Grade
    public let share: Double
    public let reasons: [String]
    public let sheets: [Sheet]
    /// Most important first.
    public let weakSpots: [WeakSpot]
    public let interruptions: [ExamState.Interruption]
}

extension ExamEngine {
    /// The step from percent to a grade is our own setting, not an official table.
    public func result() -> ExamResult {
        var sum = 0.0, weights = 0.0, dangers = 0, openDangers = 0
        var spots: [WeakSpot] = [], sheets: [ExamResult.Sheet] = []
        for r in state.finished {
            guard let q = examCase.question(r.questionID) else { continue }
            sum += r.share * q.gewicht; weights += q.gewicht
            sheets.append(.init(questionID: q.id, topic: q.thema, share: r.share,
                named: q.punkte.filter { r.points[$0.id]?.helped == false }.map(\.text),
                withHelp: q.punkte.filter { r.points[$0.id]?.helped == true }.map(\.text),
                missing: q.punkte.filter { r.points[$0.id] == nil }.map(\.text),
                modelAnswer: q.muster, sources: q.quellen))
            for e in q.fehler {
                guard let x = r.errors[e.id] else { continue }
                let danger = e.art == .gefaehrlich
                if danger { dangers += 1; if !x.admitted { openDangers += 1 } }
                spots.append(.init(kind: danger ? .dangerous : e.art == .falscheNorm ? .wrongNorm : .wrong, topic: q.thema,
                    text: e.text + (x.admitted ? " (nach Einwand korrigiert)" : ""), sources: q.quellen, rank: (danger ? 100 : 50) * (x.admitted ? 0.5 : 1)))
            }
            for p in q.punkte where p.isRequired && r.points[p.id]?.helped != false {
                let helped = r.points[p.id] != nil
                spots.append(.init(kind: helped ? .onlyWithHelp : .missing, topic: q.thema, text: p.text, sources: q.quellen,
                                   rank: (helped ? 10 : 30) * p.gewicht / 3 * q.gewicht))
            }
            for i in r.interruptions where i.reason == .rambling || i.reason == .noThesis {
                spots.append(.init(kind: i.reason == .rambling ? .rambling : .noThesis, topic: q.thema,
                    text: i.reason == .rambling ? "Nach \(i.afterWords) Wörtern unterbrochen, weil nichts Neues kam" : "Ohne Obersatz begonnen", sources: [], rank: 12))
            }
        }
        let ranked = spots.enumerated().sorted { ($1.element.rank, $0.offset) < ($0.element.rank, $1.offset) }.map(\.element)
        let p = weights > 0 ? sum / weights : 0
        var reasons: [String] = []
        let grade: Grade
        switch examCase.skala {
        case .jura18: grade = Self.lawGrade(p)
        case .med5:
            var n = p >= 0.87 ? 1 : p >= 0.73 ? 2 : p >= 0.57 ? 3 : p >= 0.42 ? 4 : 5
            if openDangers > 0 && n < 5 {
                n = 5; reasons.append("Eine gefährliche Maßnahme blieb trotz Einwand stehen. Das führt hier zu nicht ausreichend, auch wenn anderes gut war.")
            } else if dangers > 0 && n < 3 {
                n = 3; reasons.append("Eine gefährliche Maßnahme wurde erst nach dem Einwand zurückgenommen. Besser als 3 geht dann hier nicht.")
            }
            grade = Grade(value: n, label: "Note \(n)", level: ["", "sehr gut", "gut", "befriedigend", "ausreichend", "nicht ausreichend"][n], passed: n <= 4)
        }
        reasons.append("\(Int((p * 100).rounded())) Prozent der gewichteten Erwartungen erfüllt.")
        let sure = sheets.filter { $0.share >= 0.8 }.map(\.topic), thin = sheets.filter { $0.share < 0.4 }.map(\.topic)
        if !sure.isEmpty { reasons.append("Sicher: " + sure.joined(separator: ", ") + ".") }
        if !thin.isEmpty { reasons.append("Lückenhaft: " + thin.joined(separator: ", ") + ".") }
        return ExamResult(grade: grade, share: p, reasons: reasons, sheets: sheets, weakSpots: ranked, interruptions: state.finished.flatMap(\.interruptions))
    }

    static func lawGrade(_ p: Double) -> Grade {
        let steps: [(Double, Double)] = [(0, 0), (0.1, 1), (0.4, 4), (0.55, 7), (0.7, 10), (0.82, 13), (0.92, 16), (1, 18)]
        var i = 1
        while i < steps.count - 1 && p > steps[i].0 { i += 1 }
        let (x0, y0) = steps[i - 1], (x1, y1) = steps[i]
        let n = max(0, min(18, Int((y0 + (p - x0) / (x1 - x0) * (y1 - y0) + 1e-9).rounded(.down))))
        let level = n >= 16 ? "sehr gut" : n >= 13 ? "gut" : n >= 10 ? "vollbefriedigend" : n >= 7 ? "befriedigend" : n >= 4 ? "ausreichend" : n >= 1 ? "mangelhaft" : "ungenügend"
        return Grade(value: n, label: "\(n) von 18 Punkten", level: level, passed: n >= 4)
    }
}
