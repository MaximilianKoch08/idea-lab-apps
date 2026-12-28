import Foundation
import Testing
@testable import PrueferCore

/// Stands in for a model: answers with a fixed analysis, after a delay if asked.
struct FixedUnderstanding: AnswerUnderstanding {
    let name = "Test"
    let answer: @Sendable (Question, String) async throws -> Analysis
    func analyze(question: Question, text: String) async throws -> Analysis { try await answer(question, text) }
}
struct Offline: Error {}

func engine(_ caseID: String, at question: String) throws -> ExamEngine {
    let c = try examCase(caseID)
    return try ExamEngine(c, state: ExamState(spoken: c.question(question)!.frage, current: .init(questionID: question)))
}
/// Words at 2.3 per second.
func timed(_ text: String, from start: TimeInterval) -> [TimedWord] {
    text.split(separator: " ").enumerated().map { TimedWord(String($1), start: start + Double($0) / 2.3, end: start + Double($0 + 1) / 2.3) }
}

@Suite struct CaseTests {
    @Test(arguments: ["zivilrecht-lastenrad", "m3-brustschmerz"]) func caseIsComplete(_ id: String) throws {
        let c = try examCase(id)
        #expect(Set(c.fragen.flatMap(\.weiter).compactMap(\.zu) + [c.start]) == Set(c.fragen.map(\.id)))
        for q in c.fragen {
            let a = keywords(q, q.muster), required = Set(q.punkte.filter(\.isRequired).map(\.id))
            #expect(a.errors.isEmpty && !required.isEmpty)
            #expect(required.isSubset(of: a.points), "\(q.id)")
            #expect(required.isSubset(of: q.nachfragen.map(\.fehlt)), "\(q.id)")
            #expect(q.quellen.allSatisfy { c.quellen[$0] != nil })
        }
    }
    @Test func roundTrip() throws {
        let c = try examCase("m3-brustschmerz")
        let again = try JSONDecoder().decode(ExamCase.self, from: JSONEncoder().encode(c))
        #expect(again.fragen.map(\.id) == c.fragen.map(\.id) && again.fragen[4].fehler[0].art == .gefaehrlich)
    }
    @Test func brokenBranchIsRefused() throws {
        let raw = String(decoding: try fixture("m3-brustschmerz"), as: UTF8.self).replacingOccurrences(of: #""zu": "m4""#, with: #""zu": "m99""#)
        let c = try JSONDecoder().decode(ExamCase.self, from: Data(raw.utf8))
        #expect(throws: ExamEngine.CaseError.self) { try ExamEngine(c) }
    }
}

@Suite struct EngineTests {
    @Test func waitsForLateGermanNegation() throws {
        var e = try engine("m3-brustschmerz", at: "m5")
        for t in ["Nitro bekommt er", "Nitro bekommt er hier nicht, weil er hypoton ist und"] {
            #expect(e.hear(.init(text: t, finished: false), analysis: keywords(e.question, t)).action == .wait)
        }
        let t = "Ich gebe ihm Nitro unter die Zunge und dann"
        #expect(e.hear(.init(text: t, finished: false), analysis: keywords(e.question, t)).reason == .dangerous)
    }
    @Test func unknownIDsFromAModelAreIgnored() throws {
        var e = try engine("m3-brustschmerz", at: "m3")
        let a = Analysis(points: ["erfunden"], errors: [.init(id: "auch", wordEnd: 1, clauseEnded: true)], hasThesis: true, wordCount: 5, lastHit: 0)
        #expect(e.hear(.init(text: "x", finished: false), analysis: a).action == .wait)
        #expect(e.hear(.init(text: "x", finished: true), analysis: a).reason == .gap("stemi"))
        #expect(e.state.current.points.isEmpty && e.state.current.errors.isEmpty)
    }
    @Test func stateSurvivesSaving() throws {
        var e = try ExamEngine(examCase("zivilrecht-lastenrad"))
        _ = e.hear(.init(text: "§ 437 Nr. 1", finished: true), analysis: keywords(e.question, "§ 437 Nr. 1"))
        let s = try JSONDecoder().decode(ExamState.self, from: JSONEncoder().encode(e.state))
        let again = try ExamEngine(e.examCase, state: s)
        #expect(again.state.spoken == e.state.spoken && again.state.turn == 2 && again.state.current.points["norm"] != nil)
    }
}

@Suite struct SpeechTests {
    /// Plays a candidate as a growing transcript with timestamps. `pause` adds real silence after each answer.
    func speak(_ c: Candidate, pause: Bool) async throws -> ExamResult {
        let s = ExamSession(engine: try ExamEngine(examCase(c.fall)), understanding: KeywordUnderstanding())
        var heard: [TimedWord] = [], now = 1.0, n: [String: Int] = [:]
        turns: for _ in 0..<80 {
            let e = await s.engine
            if e.state.ended { break }
            let id = e.question.id, k = n[id, default: 0]; n[id] = k + 1
            let list = c.antworten[id] ?? []
            await s.examinerSpeaks(until: now)
            let words = timed(k < list.count ? list[k] : "Das weiß ich leider nicht.", from: now + 0.5)
            for w in words.dropLast() {
                heard.append(w); now = w.end
                if try await s.receive(.init(words: heard, audioTime: now)).action == .interrupt { now += 4; continue turns }
            }
            heard.append(words.last!); now = words.last!.end
            if !pause { _ = try await s.receive(.init(words: heard, audioTime: now), finished: true); now += 4; continue }
            for _ in 0..<80 { now += 0.1; if try await s.receive(.init(words: heard, audioTime: now)).text != nil { break } }
            now += 4
        }
        return await s.result()
    }

    @Test func speechGivesTheSameExamAsTyping() async throws {
        for c in try candidates() {
            let typed = try play(c).engine.result(), spoken = try await speak(c, pause: false)
            #expect(typed.grade == spoken.grade && typed.interruptions == spoken.interruptions, "\(c.id)")
            #expect(typed.sheets.map(\.share) == spoken.sheets.map(\.share), "\(c.id)")
        }
    }
    @Test func realSilenceEndsAnswersAndKeepsTheGrades() async throws {
        for c in try candidates() {
            #expect(try await speak(c, pause: true).grade == play(c).engine.result().grade, "\(c.id)")
        }
        // The dangerous step at the very end of a sentence is now cut off, which the typed run could not do.
        let c = try #require(candidates().first { $0.id == "m-korrigiert" })
        #expect(try await speak(c, pause: true).interruptions.map(\.reason) == [.dangerous])
    }
    /// Some recognisers deliver no commas or full stops. Clause ends then disappear.
    @Test func withoutPunctuation() throws {
        for c in try candidates() {
            let bare = Candidate(id: c.id, fall: c.fall, typ: c.typ, erwartet: c.erwartet, antworten: c.antworten.mapValues { $0.map { $0.filter { !".,;:!?".contains($0) } } })
            let a = try play(c).engine.result(), b = try play(bare).engine.result()
            #expect(a.grade == b.grade, "\(c.id)")
        }
    }
    @Test func endOfAnswer() {
        var t = TurnTracker(); t.beginTurn(at: 10)
        let long = timed("eins zwei drei vier fünf", from: 11), end = long.last!.end
        #expect(!t.observe(.init(words: long, audioTime: end + 4.4)).finished)
        #expect(t.observe(.init(words: long, audioTime: end + 4.6)).finished)
        #expect(!t.observe(.init(words: timed("ähm ja", from: 11), audioTime: 15)).finished)
        #expect(!t.observe(.init(words: [], audioTime: 39)).finished)
        #expect(t.observe(.init(words: [], audioTime: 41)).finished)
    }
    @Test func wordsFromBeforeTheTurnDoNotCount() {
        var t = TurnTracker(); t.beginTurn(at: 5)
        #expect(t.observe(.init(words: timed("alt alt", from: 1) + timed("neu", from: 6), audioTime: 7)).text == "neu")
    }
    @Test func recogniserMayCorrectItself() async throws {
        let s = ExamSession(engine: try engine("m3-brustschmerz", at: "m3"), understanding: KeywordUnderstanding())
        #expect(try await s.receive(.init(words: timed("ein NSTEMI der", from: 0), audioTime: 1.3)).action == .wait)
        let d = try await s.receive(.init(words: timed("ein STEMI der Hinterwand durch die rechte Koronararterie", from: 0), audioTime: 3.5), finished: true)
        #expect(d.action == .next)
    }
    @Test func slowAnalysisOfAnOldTurnIsDropped() async throws {
        let slow = FixedUnderstanding { q, t in
            if t.hasPrefix("langsam") { try await Task.sleep(for: .milliseconds(300)) }
            return KeywordUnderstanding().analyzeNow(question: q, text: t)
        }
        let s = ExamSession(engine: try engine("m3-brustschmerz", at: "m5"), understanding: slow)
        async let late = s.receive(.init(words: timed("langsam ich gebe Nitro unter die Zunge und dann", from: 0), audioTime: 4))
        try await Task.sleep(for: .milliseconds(80))
        _ = try await s.receive(.init(words: timed("kein Nitro", from: 0), audioTime: 5), finished: true)
        let d = try await late
        #expect(d.action == .wait && d.reason == .staleAnalysis)
        #expect(await s.engine.state.current.errors.isEmpty)
    }
    @Test func fallbackWhenTheModelFails() async throws {
        let s = ExamSession(engine: try engine("m3-brustschmerz", at: "m3"), understanding: FixedUnderstanding { _, _ in throw Offline() }, fallback: KeywordUnderstanding())
        #expect(try await s.receive(.init(words: timed("ein STEMI", from: 0), audioTime: 1), finished: true).reason == .gap("inf"))
    }
}
