#if DEBUG
import SwiftUI
import PrueferCore

/// Screens for the CI pictures, filled by really playing the written candidates through the core.
struct SceneView: View {
    let scene: String
    @Environment(ExamStore.self) private var store
    @State private var auto: ExamModel?

    var body: some View {
        switch scene {
        case "case": NavigationStack { CaseView(examCase: store.cases[0]) }
        case "listening": exam("zivilrecht-lastenrad", "j-gut", until: "z4") { $0.phase = .listening; $0.level = 0.8; $0.heard = "Herr Vogt. Nach § 477 Absatz 1 wird vermutet, dass das Rad schon bei der Übergabe mangelhaft war, wenn sich der Mangel innerhalb" }
        case "cut": exam("zivilrecht-lastenrad", "j-gut", until: "z4") {
            let q = $0.examCase.question("z4")!
            $0.phase = .examiner; $0.cutIn = true; $0.line = q.fehler.first { $0.id == "kaeufer" }!.einwand
            $0.cutOff = "Eindeutig: Frau Kern muss beweisen, dass der Mangel von Anfang an da war, und wenn"
        }
        case "danger": exam("m3-brustschmerz", "m-gut", until: "m5") {
            let q = $0.examCase.question("m5")!
            $0.phase = .examiner; $0.cutIn = true; $0.line = q.fehler.first { $0.art == .gefaehrlich }!.einwand
            $0.cutOff = "Ich gebe zwei Hübe Nitro unter die Zunge, das nimmt sofort"
        }
        case "startkeywords": StartView(availability: .deviceTooOld)
        case "unheard": exam("zivilrecht-lastenrad", "j-gut", until: "z4") { $0.phase = .paused; $0.problem = .voiceWithoutWords }
        case "typing": exam("m3-brustschmerz", "m-gut", until: "m2") { $0.mode = .type; $0.phase = .listening; $0.draft = "Ich denke an ein akutes Koronarsyndrom, eine Aortendissektion und eine" }
        case "paused": exam("zivilrecht-lastenrad", "j-gut", until: "z3") { $0.phase = .paused }
        case "result": NavigationStack { ResultView(exam: Rehearsal.play("zivilrecht-lastenrad", "j-mittel"), close: {}) }
        case "resultm3": NavigationStack { ResultView(exam: Rehearsal.play("m3-brustschmerz", "m-falsch"), close: {}) }
        case "trial": NavigationStack { TrialView(startsWithModel: false) }
        case "trialmodel": NavigationStack { TrialView(startsWithModel: true) }
        case "autoplay": autoplay
        default: StartView()
        }
    }

    private func exam(_ id: String, _ candidate: String, until q: String, _ set: (ExamModel) -> Void) -> some View {
        let m = ExamModel(saved: Rehearsal.play(id, candidate, until: q), mode: .speak, store: nil, finder: nil)!
        set(m)
        return ExamView(model: m, frozen: true)
    }

    /// The real sitting with a typed candidate, start to grade. Writes the outcome for the CI.
    @ViewBuilder private var autoplay: some View {
        if let auto { ExamView(model: auto) } else {
            Color.clear.task {
                let fresh = try! ExamEngine(store.cases[0])
                let m = ExamModel(saved: SavedExam(caseID: fresh.examCase.id, state: fresh.state), mode: .type, store: store, finder: nil)!
                m.speaksAloud = false; m.tick = .milliseconds(15)
                auto = m
                await Rehearsal.type(into: m, candidate: "j-gut")
            }
        }
    }
}

@MainActor enum Rehearsal {
    static func play(_ caseID: String, _ candidate: String, until stop: String? = nil) -> SavedExam {
        var e = try! ExamEngine(Library.examCase(caseID)), n: [String: Int] = [:], words = 0
        let answers = try! Library.answers(candidate: candidate), keywords = SpokenUnderstanding()
        while !e.state.ended, e.question.id != stop {
            let q = e.question, k = n[q.id, default: 0]; n[q.id] = k + 1
            let list = answers[q.id] ?? [], text = k < list.count ? list[k] : "Das weiß ich leider nicht."
            let w = text.split(separator: " ").map(String.init)
            var cut = false
            for i in 1..<max(1, w.count) {
                let part = w[..<i].joined(separator: " ")
                if e.hear(.init(text: part, finished: false), analysis: keywords.analyze(question: q, text: part)).action == .interrupt { cut = true; break }
            }
            if !cut { _ = e.hear(.init(text: text, finished: true), analysis: keywords.analyze(question: q, text: text)) }
            words += 1
        }
        return SavedExam(caseID: caseID, state: e.state, keywordsOnly: words)
    }

    static func type(into m: ExamModel, candidate: String) async {
        let answers = try! Library.answers(candidate: candidate)
        var n: [String: Int] = [:]
        let start = Date()
        while m.phase != .over, Date().timeIntervalSince(start) < 120 {
            try? await Task.sleep(for: .milliseconds(20))
            guard m.phase == .listening else { continue }
            let id = m.saved.state.current.questionID, k = n[id, default: 0]; n[id] = k + 1
            let list = answers[id] ?? []
            for w in (k < list.count ? list[k] : "Das weiß ich leider nicht.").split(separator: " ") where m.phase == .listening {
                m.draft += (m.draft.isEmpty ? "" : " ") + w
                try? await Task.sleep(for: .milliseconds(25))
            }
            m.finishAnswer()
            while m.phase == .listening, Date().timeIntervalSince(start) < 120 { try? await Task.sleep(for: .milliseconds(5)) }
        }
        let expected = play("zivilrecht-lastenrad", candidate).engine!.result().grade, got = m.saved.engine!.result().grade
        let line = "autoplay \(m.phase == .over && got == expected ? "OK" : "FAILED"): \(got.label), expected \(expected.label), \(m.saved.state.finished.count) questions, \(Int(Date().timeIntervalSince(start))) s"
        try? line.write(to: URL.documentsDirectory.appending(path: "autoplay.txt"), atomically: true, encoding: .utf8)
    }
}
#endif
