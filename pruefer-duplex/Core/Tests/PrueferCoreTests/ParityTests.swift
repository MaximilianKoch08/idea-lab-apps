import Foundation
import Testing
@testable import PrueferCore

/// Since 28 December 2026 Swift leads and the JavaScript prototype is history. Its recorded run still checks what was not meant to change:
/// the engine's rules (fed with the prototype's own findings) and the point search, exactly, step by step.
/// Finding errors deliberately differs: the prototype cut off "Diuretika vermeide ich" and missed "Ich gebe Nitro, damit er keine Schmerzen hat".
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

    /// Same questions, same decisions, same grades. An interruption may come a little later, because the sentence is heard out.
    @Test func twelveCandidatesGetTheSameExam() throws {
        let js = ref["kandidaten"] as! [[String: Any]], all = try candidates()
        #expect(all.count == 12 && js.count == 12)
        for (c, j) in zip(all, js) {
            let r = try play(c), log = j["log"] as! [[Any]], result = r.engine.result(), want = j["ergebnis"] as! [String: Any]
            #expect(r.log.map { [$0.question, $0.action, $0.reason, $0.examiner] } == log.map { [$0[0] as? String, $0[2] as? String, $0[3] as? String, $0[4] as? String] }, "\(c.id)")
            for (a, b) in zip(r.log, log) where a.said != b[1] as? String {
                let mine = a.said.split(separator: " ").count, theirs = (b[1] as! String).split(separator: " ").count
                #expect((1...5).contains(mine - theirs), "\(c.id): \(a.said)")
            }
            #expect(result.grade.value == want["note"] as? Int && abs(result.share - (want["prozent"] as! NSNumber).doubleValue) < 1e-9, "\(c.id)")
            #expect(result.weakSpots.map { [$0.kind.rawValue, $0.topic, $0.text] } == want["schwach"] as? [[String]], "\(c.id)")
        }
    }

    @Test func rulesAndPointSearchMatchStepByStep() throws {
        var steps = 0, otherErrors: [String] = []
        for (n, run) in (ref["zufall"] as! [[String: Any]]).enumerated() {
            var e = try ExamEngine(examCase(run["fall"] as! String))
            for s in run["schritte"] as! [[Any]] {
                steps += 1
                let q = e.question, text = s[1] as! String, a = keywords(q, text), j = s[5] as! [Any]
                #expect(q.id == s[0] as? String)
                #expect(a.points == j[0] as? [String], "\(n): \(text)")
                #expect(a.hasThesis == (j[2] as! NSNumber).boolValue)
                #expect(a.wordCount == j[3] as? Int)
                #expect(a.lastHit == j[4] as? Int, "\(n): \(text)")
                let theirs = (j[1] as! [[Any]]).map { Analysis.FoundError(id: $0[0] as! String, wordEnd: $0[1] as! Int, clauseEnded: ($0[2] as! NSNumber).boolValue) }
                if a.errors.map(\.id) != theirs.map(\.id) { otherErrors.append("\(q.id) now \(a.errors.map(\.id)) before \(theirs.map(\.id)): \(text)") }
                let given = Analysis(points: a.points, errors: theirs, hasThesis: a.hasThesis, wordCount: a.wordCount, lastHit: a.lastHit)
                let d = e.hear(.init(text: text, seconds: (s[2] as! NSNumber).doubleValue, silence: (s[3] as! NSNumber).doubleValue / 1000, finished: (s[4] as! NSNumber).boolValue), analysis: given)
                #expect(germanAction[d.action] == s[6] as? String, "\(n): \(text)")
                #expect(germanReason(d) == s[7] as? String, "\(n): \(text)")
                #expect(d.text == s[8] as? String)
            }
            compare(e.result(), run["ergebnis"] as! [String: Any], "Zufall \(n)")
        }
        print("Vergleich mit JavaScript:", steps, "Zufallsschritte,", otherErrors.count, "mit anderem Fehlerbefund")
        // The two: "naja naja naja diuretik ohne hängt". A word salad; "ohne" now only counts in front of the thing.
        #expect(steps == 7114 && otherErrors.count == 2, "\(otherErrors)")
    }
}
