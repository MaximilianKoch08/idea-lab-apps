import AVFoundation
import Observation
import SwiftUI
import PrueferCore

/// One sitting: examiner speaks, candidate answers, the core decides who is next.
@MainActor @Observable
final class ExamModel {
    enum Phase { case preparing, examiner, listening, considering, paused, over }
    enum Mode: String { case speak, type }

    let examCase: ExamCase
    var mode: Mode
    var phase = Phase.preparing
    /// What the examiner said last, and whether it cut the candidate off.
    var line: String
    var cutIn = false
    var heard = ""
    /// The words the examiner interrupted.
    var cutOff: String?
    var draft = ""
    var level: Float = 0
    var notice: String?
    /// Why the exam stopped by itself. The unheard answer is not graded.
    var problem: SpeechProblem?
    /// No language model on this iPhone: the examiner is a keyword search and must not call itself an AI.
    let keywordsOnly: Bool
    var questionNumber = 1
    private(set) var saved: SavedExam

    @ObservationIgnored private let live: LiveExam
    @ObservationIgnored private let store: ExamStore?
    @ObservationIgnored private let voice = ExaminerVoice()
    @ObservationIgnored private var input: SpeechInput?
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var finishAsked = false
    @ObservationIgnored private var dontKnow = false
    @ObservationIgnored private var tracker = TurnTracker()
    @ObservationIgnored private var hearing = HearingCheck()
    @ObservationIgnored private var silentTurns = 0
    @ObservationIgnored private let baseRead: (Int, Int)
    /// Off for the automatic run on CI, which has no speaker and no time.
    @ObservationIgnored var speaksAloud = true
    @ObservationIgnored var tick = Duration.milliseconds(200)

    init?(saved: SavedExam, mode: Mode, store: ExamStore?, finder: (any PointFinder)? = AppleFinder.make()) {
        guard let engine = saved.engine else { return nil }
        self.saved = saved; self.mode = mode; self.store = store
        examCase = engine.examCase
        line = saved.state.spoken
        keywordsOnly = finder == nil
        live = LiveExam(engine: engine, finder: finder)
        baseRead = (saved.readByModel, saved.keywordsOnly)
        questionNumber = saved.state.finished.count + 1
    }

    var reads: Bool { mode == .type }
    /// Words the recogniser should expect: norms and terms from the case, not the answers' wording.
    private var terms: [String] {
        let fixed = examCase.skala == .jura18
            ? ["BGB", "Nacherfüllung", "Gefahrübergang", "Verbrauchsgüterkauf", "Beweislastumkehr", "Gewährleistungsausschluss", "Selbstvornahme", "Fristsetzung", "Paragraf 437", "Paragraf 439", "Paragraf 823"]
            : ["EKG", "STEMI", "Troponin", "Nitro", "ASS", "Heparin", "Lysetherapie", "PCI", "Defibrillator", "Vorhofflimmern", "Rechtsherzinfarkt", "V4R"]
        return fixed
    }

    // MARK: What the buttons do

    func start() {
        guard run == nil else { return }
        run = Task { await sit() }
    }
    func finishAnswer() { finishAsked = true }
    func giveUp() { dontKnow = true; finishAsked = true }
    /// The candidate has read the question and does not want to hear the rest.
    func skipVoice() { voice.stop() }
    func pause() {
        guard phase != .over, phase != .paused else { return }
        run?.cancel(); run = nil
        voice.stop(); input?.stop(); input = nil
        phase = .paused
    }
    func resume() { problem = nil; silentTurns = 0; finishAsked = false; dontKnow = false; phase = .preparing; start() }
    func leave() { run?.cancel(); run = nil; voice.stop(); input?.stop(); input = nil }

    func switchMode() {
        mode = mode == .speak ? .type : .speak
        let words = heard
        pause()
        if mode == .type { draft = words }
        resume()
    }

    // MARK: The sitting

    private func sit() async {
        if speaksAloud { AppleFinder.warmUp() }
        if mode == .speak {
            let i = SpeechInput()
            do {
                try await i.prepare(terms: terms) { [weak self] in self?.notice = $0 }
                input = i
            } catch {
                i.stop()
                mode = .type
                notice = (error as? SpeechProblem)?.text ?? "Das Mikrofon lässt sich gerade nicht starten. Bitte tippen Sie Ihre Antworten."
            }
        } else if speaksAloud {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        if Task.isCancelled { input?.stop(); input = nil; return }
        let fresh = saved.state.finished.isEmpty && saved.state.current.turns.isEmpty
        if fresh, speaksAloud {
            line = keywordsOnly ? examCase.eroeffnung.replacingOccurrences(of: "ein KI-Prüfer", with: "ein Computerprogramm ohne KI-Modell") : examCase.eroeffnung
            phase = .examiner
            await say(line)
        }
        var text = await live.engine.state.spoken
        while !Task.isCancelled {
            line = text
            withAnimation(cutIn ? .spring(duration: 0.22, bounce: 0.12) : .smooth(duration: 0.45)) { phase = .examiner }
            await say(text)
            if Task.isCancelled { return }
            if await live.engine.state.ended { break }
            guard let d = await listen() else { return }
            await keep()
            text = d.text ?? ""
        }
        if Task.isCancelled { return }
        input?.stop(); input = nil
        phase = .over
    }

    private func say(_ text: String) async {
        input?.close()
        guard speaksAloud else { return }
        await voice.speak(text)
    }

    /// One turn of the candidate. Nil if the exam was paused.
    private func listen() async -> Decision? {
        heard = ""; draft = mode == .type ? draft : ""; finishAsked = false; dontKnow = false
        hearing = HearingCheck()
        if let input { input.open(); tracker.beginTurn(at: input.turnStart) }
        withAnimation(.smooth(duration: 0.45)) { phase = .listening }
        while true {
            try? await Task.sleep(for: tick)
            if Task.isCancelled { return nil }
            if finishAsked, !dontKnow, let input { await input.settle() }
            if Task.isCancelled { return nil }
            let o = observe()
            if let p = trouble(o) { stop(because: p); return nil }
            switch await live.hear(o) {
            case .wait: continue
            case .verify:
                // In the background: the candidate goes on talking.
                Task { await live.verify() }
            case .consider:
                input?.close()
                withAnimation(.smooth(duration: 0.3)) { phase = .considering }
                let d = await live.conclude()
                cutIn = false; cutOff = nil; draft = ""
                return d
            case .speak(let d):
                input?.close()
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                cutIn = true; cutOff = o.text; draft = ""
                return d
            }
        }
    }

    /// Before anything is graded: did the phone really hear this turn?
    private func trouble(_ o: Heard) -> SpeechProblem? {
        guard mode == .speak, !dontKnow, let input else { return nil }
        if let p = input.problem { return p }
        if hearing.isDeaf(text: o.text, voiced: input.voiced, finished: o.finished) { return .voiceWithoutWords }
        guard o.finished else { return nil }
        silentTurns = o.text.isEmpty ? silentTurns + 1 : 0
        return silentTurns >= 2 ? .nobodyThere : nil
    }

    /// Pauses with a reason. The question is asked again after "Noch einmal versuchen" or "Tippen".
    private func stop(because p: SpeechProblem) {
        pause()
        problem = p
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
    func typeInstead() { mode = .type; draft = heard; resume() }

    private func observe() -> Heard {
        if dontKnow {
            let said = mode == .type ? draft : heard
            return Heard(text: said.isEmpty ? "Das weiß ich nicht." : said, finished: true)
        }
        guard mode == .speak, let input else {
            // The word being typed does not count yet, and a typing pause is not a silence.
            let whole = finishAsked ? draft : draft.lastIndex(where: \.isWhitespace).map { String(draft[..<$0]) } ?? ""
            return Heard(text: whole, finished: finishAsked)
        }
        let p = input.transcript
        let o = tracker.observe(p, finished: finishAsked, quietFor: input.quietFor)
        level = input.level
        heard = o.text
        return o
    }

    private func keep() async {
        saved.state = await live.engine.state
        saved.readByModel = baseRead.0 + (await live.readByModel)
        saved.keywordsOnly = baseRead.1 + (await live.keywordsOnly)
        questionNumber = saved.state.finished.count + (saved.state.ended ? 0 : 1)
        store?.save(saved)
    }
}
