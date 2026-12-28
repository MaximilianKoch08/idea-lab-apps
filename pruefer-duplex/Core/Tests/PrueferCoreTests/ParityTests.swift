import Foundation
import Testing
@testable import PrueferCore

/// Compares every step with the JavaScript engine of the web prototype. Reference: tools/dump-js.js.
@Suite struct ParityTests {
    let ref: [String: Any]
    init() throws { ref = try JSONSerialization.jsonObject(with: fixture("js-referenz")) as! [String: Any] }

    func compare(_ r: ExamResult, _ js: [String: Any], _ who: String) {
        #expect(r.grade.value == js["note"] as? Int, "\(who)")
        #expect(r.grade.level == js["stufe"] as? String)
        #expect(abs(r.share - (js["prozent"] as! NSNumber).doubleValue) < 1e-9, "\(who)")
        #expect(r.reasons == js["gruende"] as? [String], "\(who)")
        let sheets = js["je"] as! [[Any]]
        #expect(r.sheets.map(\.questionID) == sheets.map { $0[0] as! String })
        for (a, b) in zip(r.sheets, sheets) { #expect(abs(a.share - (b[1] as! NSNumber).doubleValue) < 1e-9) }
        #expect(r.weakSpots.map { [$0.kind.rawValue, $0.topic, $0.text] } == js["schwach"] as? [[String]], "\(who)")
        let label: (Reason) -> String = { germanReason(Decision(action: .interrupt, reason: $0, text: nil, questionID: "", turn: 0))! }
        let cuts = js["unterbrechungen"] as! [[Any]]
        #expect(r.interruptions.map { "\($0.questionID) \(label($0.reason)) \($0.afterWords)" } == cuts.map { "\($0[0]) \($0[1]) \($0[2])" }, "\(who)")
    }

    @Test func twelveCandidatesMatchStepByStep() throws {
        let js = ref["kandidaten"] as! [[String: Any]], all = try candidates()
        #expect(all.count == 12 && js.count == 12)
        for (c, j) in zip(all, js) {
            let r = try play(c)
            let log = (j["log"] as! [[Any]]).map { Step(question: $0[0] as! String, said: $0[1] as! String, action: $0[2] as! String, reason: $0[3] as? String, examiner: $0[4] as? String) }
            #expect(r.log == log, "\(c.id)")
            compare(r.engine.result(), j["ergebnis"] as! [String: Any], c.id)
        }
    }

    @Test func randomAnswersMatchStepByStep() throws {
        var steps = 0
        for (n, run) in (ref["zufall"] as! [[String: Any]]).enumerated() {
            var e = try ExamEngine(examCase(run["fall"] as! String))
            for s in run["schritte"] as! [[Any]] {
                steps += 1
                let q = e.question, text = s[1] as! String, a = keywords(q, text), j = s[5] as! [Any]
                #expect(q.id == s[0] as? String)
                #expect(a.points == j[0] as? [String], "\(n): \(text)")
                #expect(a.errors.map { "\($0.id) \($0.wordEnd) \($0.clauseEnded)" } == (j[1] as! [[Any]]).map { "\($0[0]) \($0[1]) \(($0[2] as! NSNumber).boolValue)" }, "\(n): \(text)")
                #expect(a.hasThesis == (j[2] as! NSNumber).boolValue)
                #expect(a.wordCount == j[3] as? Int)
                #expect(a.lastHit == j[4] as? Int, "\(n): \(text)")
                let d = e.hear(.init(text: text, seconds: (s[2] as! NSNumber).doubleValue, silence: (s[3] as! NSNumber).doubleValue / 1000, finished: (s[4] as! NSNumber).boolValue), analysis: a)
                #expect(germanAction[d.action] == s[6] as? String, "\(n): \(text)")
                #expect(germanReason(d) == s[7] as? String, "\(n): \(text)")
                #expect(d.text == s[8] as? String)
            }
            compare(e.result(), run["ergebnis"] as! [String: Any], "Zufall \(n)")
        }
        print("Vergleich mit JavaScript:", steps, "Zufallsschritte")
        #expect(steps > 1000)
    }
}
