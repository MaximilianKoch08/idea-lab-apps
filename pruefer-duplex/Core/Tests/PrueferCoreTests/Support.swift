import Foundation
@testable import PrueferCore

func fixture(_ name: String) throws -> Data {
    // Cases and answers ship with the app, so they live in the package itself.
    if let data = try? Library.data(name) { return data }
    return try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/" + name, withExtension: "json")!)
}
func load<T: Decodable>(_ type: T.Type, _ name: String) throws -> T { try JSONDecoder().decode(type, from: fixture(name)) }
func examCase(_ id: String) throws -> ExamCase { try load(ExamCase.self, id) }

struct Candidate: Decodable, Sendable {
    struct Expected: Decodable, Sendable { let min, max: Int; let unterbricht: [[String]] }
    let id, fall, typ: String
    let erwartet: Expected
    let antworten: [String: [String]]
}
struct CandidateFile: Decodable { let kandidaten: [Candidate] }
func candidates() throws -> [Candidate] { try load(CandidateFile.self, "kandidaten").kandidaten }

struct Step: Equatable { let question, said, action: String; let reason, examiner: String? }

let germanAction: [Decision.Action: String] = [.wait: "warten", .interrupt: "unterbrechen", .followUp: "nachfragen", .next: "weiter", .end: "ende"]
func germanReason(_ d: Decision) -> String? {
    switch d.reason {
    case nil: nil
    case .dangerous: "gefährlich"
    case .wrongNorm: "falsche Norm"
    case .wrong: d.action == .followUp ? "Fehler" : "falsch"
    case .noThesis: "kein Obersatz"
    case .rambling: "abgeschweift"
    case .gap(let p): "Lücke: " + p
    case .deepening(let p): "Vertiefung: " + p
    case .nextQuestion: "nächste Frage"
    case .strongBranch: "stark"
    case .weakBranch: "schwach"
    case .staleAnalysis: "veraltete Analyse"
    }
}
typealias Analyze = @Sendable (Question, String) -> Analysis
let keywords: Analyze = { KeywordUnderstanding().analyzeNow(question: $0, text: $1) }

/// Same replay as simulate.js: word by word at 2.3 words per second.
func play(_ c: Candidate, _ understand: Analyze = keywords) throws -> (log: [Step], engine: ExamEngine) {
    var e = try ExamEngine(examCase(c.fall)), n: [String: Int] = [:], log: [Step] = []
    for _ in 0..<80 where !e.state.ended {
        let q = e.question, k = n[q.id, default: 0]; n[q.id] = k + 1
        let list = c.antworten[q.id] ?? [], text = k < list.count ? list[k] : "Das weiß ich leider nicht."
        let w = text.split(separator: " ").map(String.init)
        var step: Step?
        for i in 1..<max(1, w.count) {
            let part = w[..<i].joined(separator: " ")
            let d = e.hear(.init(text: part, seconds: Double(i) / 2.3, finished: false), analysis: understand(q, part))
            if d.action == .interrupt { step = Step(question: q.id, said: part + " –", action: "unterbrechen", reason: germanReason(d), examiner: d.text); break }
        }
        if step == nil {
            let d = e.hear(.init(text: text, seconds: Double(w.count) / 2.3, silence: 1.5, finished: true), analysis: understand(q, text))
            step = Step(question: q.id, said: text, action: germanAction[d.action]!, reason: germanReason(d), examiner: d.text)
        }
        log.append(step!)
    }
    return (log, e)
}
