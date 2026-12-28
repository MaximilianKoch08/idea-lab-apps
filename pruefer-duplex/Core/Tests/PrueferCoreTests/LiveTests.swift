import Foundation
import Testing
@testable import PrueferCore

struct FixedFinder: PointFinder {
    let answer: @Sendable (PointSheet) async throws -> [ClaimedPoint]
    func claims(_ sheet: PointSheet) async throws -> [ClaimedPoint] { try await answer(sheet) }
}

@Suite struct SpokenFormTests {
    @Test(arguments: [
        ("Paragraf vierhundertsiebenunddreißig Nummer eins", "Paragraf 437 Nr 1"),
        ("Paragraf vierhundertsiebenunddreißig, vierhundertneununddreißig BGB", "Paragraf 437, 439 BGB"),
        ("nach zwei Jahren und einem Monat", "nach zwei Jahren und einem Monat"),
        ("Paragraf dreizehn und vierzehn", "Paragraf 13 und 14"),
        ("ich gebe A S S und schreibe V vier R", "ich gebe ASS und schreibe V4R"),
        ("§ 280 Absatz eins", "§ 280 Absatz 1"), ("das ist hundertzwölf", "das ist 112"),
        ("Hunderte Fälle und a priori", "Hunderte Fälle und a priori"), ("", ""), ("– …", "– …"),
    ]) func numbers(_ said: String, _ want: String) { #expect(SpokenForm.forMatching(said) == want) }

    @Test func spokenNormIsRecognised() throws {
        let q = try #require(Library.examCase("zivilrecht-lastenrad").question("z1"))
        #expect(SpokenUnderstanding().analyze(question: q, text: "Aus Paragraf vierhundertsiebenunddreißig Nummer eins").points.contains("norm"))
    }
    /// Written answers must not change their grade because of the spoken form.
    @Test func writtenCandidatesKeepTheirGrades() throws {
        for c in try candidates() {
            let plain = try play(c).engine.result(), spoken = try play(c) { SpokenUnderstanding().analyze(question: $0, text: $1) }.engine.result()
            #expect(plain.grade == spoken.grade, "\(c.id)")
        }
    }
    @Test func voice() { #expect(SpokenForm.forVoice("§ 437 Nr. 1 BGB?") == "Paragraf 437 Nummer 1 B G B?") }
}

@Suite struct QuoteTests {
    func sheet(_ text: String) throws -> PointSheet {
        PointSheet(question: try #require(Library.examCase("zivilrecht-lastenrad").question("z4")), answer: text)
    }
    @Test func inventedQuotesAndNumbersAreRejected() throws {
        let c = try sheet("Das bleibt an Herrn Vogt hängen.").check([
            .init(number: 3, quote: "bleibt an Herrn Vogt"), .init(number: 1, quote: "Vermutung des § 477"), .init(number: 2, quote: "Vogt"),
            .init(number: 9, quote: "an Herrn Vogt"), .init(number: 0, quote: "an Herrn Vogt"), .init(number: 2, quote: "")])
        #expect(c.accepted.map(\.id) == ["vogt"] && c.accepted[0].wordEnd == 5)
        #expect(c.rejected.count == 5)
    }
    @Test func caseAndPunctuationDoNotMatter() throws {
        #expect(try sheet("Ja, das Gesetz unterstellt, dass es so war.").check([.init(number: 1, quote: "Gesetz unterstellt dass")]).accepted.count == 1)
        #expect(try sheet("").check([.init(number: 1, quote: "irgendwas hier")]).accepted.isEmpty)
    }
    @Test func promptHoldsEveryPointButNoPatterns() throws {
        let s = try sheet("Hallo"), p = s.prompt
        #expect(s.points.allSatisfy { p.contains($0.text) } && !p.contains("beweislastumkehr"))
    }
}

@Suite struct LiveExamTests {
    func live(_ f: (any PointFinder)?, _ q: String = "z4", timeout: TimeInterval = 5) throws -> LiveExam {
        LiveExam(engine: try engine("zivilrecht-lastenrad", at: q), finder: f, timeout: timeout)
    }
    static let long = "Also wenn man sich das einmal in Ruhe ansieht und die ganze Lage bedenkt dann wuerde ich meinen dass das am Ende an ihm haengen bleibt weil er das ja verkauft hat und weil das Gesetz da eben etwas annimmt zu seinen Lasten"

    @Test func modelStopsAnUnfairRambleInterruption() async throws {
        let l = try live(FixedFinder { _ in [.init(number: 3, quote: "zu seinen Lasten")] })
        #expect(await l.hear(.init(text: Self.long, finished: false)) == .verify)
        #expect(await l.hear(.init(text: Self.long, finished: true)) == .wait)  // busy, the app asks again
        await l.verify()
        #expect(await l.hear(.init(text: Self.long, finished: false)) == .wait)
    }
    @Test func rambleStillInterruptsWhenModelFindsNothing() async throws {
        let l = try live(FixedFinder { _ in [] })
        #expect(await l.hear(.init(text: Self.long, finished: false)) == .verify)
        await l.verify()
        guard case .speak(let d) = await l.hear(.init(text: Self.long, finished: false)) else { Issue.record("no interruption"); return }
        #expect(d.reason == .rambling)
    }
    @Test func dangerInterruptsWithoutWaitingForTheModel() async throws {
        let l = LiveExam(engine: try engine("m3-brustschmerz", at: "m5"), finder: FixedFinder { _ in Issue.record("asked the model"); return [] })
        guard case .speak(let d) = await l.hear(.init(text: "Ich gebe ihm Nitro unter die Zunge und dann", finished: false)) else { Issue.record("no interruption"); return }
        #expect(d.reason == .dangerous)
    }
    @Test func finishedAnswerIsReadByTheModel() async throws {
        let l = try live(FixedFinder { s in (1...s.points.count).map { .init(number: $0, quote: "haengen bleibt") } })
        #expect(await l.hear(.init(text: Self.long, finished: true)) == .consider)
        #expect(await l.conclude()?.action == .next)
        #expect(await l.engine.state.finished[0].points.count == 3)
        #expect(await l.readByModel == 1)
    }
    @Test func brokenOrSlowModelFallsBackToKeywords() async throws {
        for f in [FixedFinder { _ in throw Offline() }, FixedFinder { _ in try await Task.sleep(nanoseconds: 60_000_000_000); return [] }] {
            let l = try live(f, timeout: 0.1)
            _ = await l.hear(.init(text: "Nach § 477 wird das vermutet.", finished: true))
            #expect(await l.conclude()?.reason == .gap("jahr"))
            #expect(await l.keywordsOnly == 1)
            #expect(await l.lastModelError != nil)
        }
    }
    /// The app's path (spoken form, no model) gives every written candidate the same grade as the reference engine.
    @Test func sameGradesAsReferenceWithoutModel() async throws {
        for c in try candidates() {
            let l = LiveExam(engine: try ExamEngine(examCase(c.fall)))
            var n: [String: Int] = [:]
            for _ in 0..<80 {
                let e = await l.engine
                if e.state.ended { break }
                let id = e.question.id, k = n[id, default: 0]; n[id] = k + 1
                let list = c.antworten[id] ?? [], text = k < list.count ? list[k] : "Das weiß ich leider nicht."
                let w = text.split(separator: " ").map(String.init)
                var cut = false
                for i in 1..<max(1, w.count) {
                    if case .speak = await l.hear(.init(text: w[..<i].joined(separator: " "), seconds: Double(i) / 2.3, finished: false)) { cut = true; break }
                }
                if !cut { _ = await l.hear(.init(text: text, seconds: Double(w.count) / 2.3, silence: 1.5, finished: true)); _ = await l.conclude() }
            }
            let reference = try play(c).engine.result().grade
            #expect(await l.engine.result().grade == reference, "\(c.id)")
        }
    }
}

@Suite struct AssemblerTests {
    @Test func phrasesReplaceAndSettle() {
        var a = TranscriptAssembler()
        a.phrase(TranscriptAssembler.spread("Frau Karn", from: 0, to: 1), isFinal: false)
        a.phrase(TranscriptAssembler.spread("Frau Kern könnte", from: 0, to: 1.5), isFinal: true)
        a.phrase(TranscriptAssembler.spread("einen", from: 2, to: 2.4), isFinal: false)
        #expect(a.words.map(\.text) == ["Frau", "Kern", "könnte", "einen"] && a.words[1].start == 0.5)
    }
    @Test func recogniserThatStartsOverKeepsOldWords() {
        var a = TranscriptAssembler()
        a.whole(["Frau", "Kern", "könnte", "einen"], at: 1)
        a.whole(["Frau", "Kern", "könnte", "einen", "Anspruch"], at: 2)
        #expect(a.words[4].start == 2 && a.words[0].start == 1)
        a.whole(["haben"], at: 5)
        #expect(a.words.map(\.text) == ["Frau", "Kern", "könnte", "einen", "Anspruch", "haben"])
    }
}

@Suite struct TrialTests {
    @Test func keywordsAloneFailTheOwnWordsTest() async throws {
        let t = try OwnWordsTrial()
        #expect(t.items.filter { !$0.isControl }.map(\.expected.count).reduce(0, +) == OwnWordsTrial.total)
        #expect(t.items.filter(\.isControl).count == 18)
        var rows: [OwnWordsTrial.Row] = []
        for i in t.items { rows.append(await t.run(i, finder: nil)) }
        let s = OwnWordsTrial.summary(rows)
        #expect(s.hits == 2 && s.wrongCredits == 0 && !s.passed)
    }
    @Test func aModelThatClaimsEverythingFailsToo() async throws {
        let t = try OwnWordsTrial(), yes = FixedFinder { s in
            let quote = s.answer.split(separator: " ").prefix(3).joined(separator: " ")
            return s.points.indices.map { .init(number: $0 + 1, quote: quote) }
        }
        var rows: [OwnWordsTrial.Row] = []
        for i in t.items { rows.append(await t.run(i, finder: yes)) }
        let s = OwnWordsTrial.summary(rows)
        #expect(s.hits == 18 && s.wrongCredits > 0 && !s.passed)
        #expect(OwnWordsTrial.report(rows, device: "Test").contains("Found 18 of 18"))
    }
}
