import Foundation

/// Runs one exam for the app: quick keyword search on every update, the slow model only where it matters.
///
/// - A dangerous or wrong step interrupts from the keyword search alone. No model delay.
/// - Before "you are rambling" or "no thesis", the model reads the answer first, so a correct answer in plain words is not cut off.
/// - When an answer is finished, the model reads it before it is graded.
/// - An error found by keywords costs the grade only if the model confirms it (without a model, or if it fails, the keywords count).
public actor LiveExam {
    public enum Outcome: Sendable, Equatable {
        case wait
        /// Keep listening, but call `verify()`.
        case verify
        /// The answer is over. Stop listening and call `conclude()`.
        case consider
        case speak(Decision)
    }

    public private(set) var engine: ExamEngine
    /// Answers the model read, and answers graded by keywords only.
    public private(set) var readByModel = 0, keywordsOnly = 0
    public private(set) var lastModelError: String?

    private let finder: (any PointFinder)?
    private let timeout: TimeInterval
    private let quick = SpokenUnderstanding()
    private var known: [PointSheet.Checked.Hit] = []
    private var readWords = 0, modelAnswered = false
    private var pending: Heard?
    static let rereadAfter = 12
    /// What the exam allows the model per answer. The own-words test uses the same limit.
    public static let modelLimit: TimeInterval = 8
    /// Errors that interrupted somebody and that the model is reading again while the examiner speaks.
    private var recheck: Task<Void, Never>?

    public init(engine: ExamEngine, finder: (any PointFinder)? = nil, timeout: TimeInterval = LiveExam.modelLimit) {
        self.engine = engine; self.finder = finder; self.timeout = timeout
    }

    public func hear(_ o: Heard) -> Outcome {
        guard pending == nil, !engine.state.ended else { return .wait }
        let a = analysis(o.text)
        if o.finished {
            pending = o
            return .consider
        }
        var trial = engine
        let d = trial.hear(o, analysis: a)
        guard d.action == .interrupt else { return .wait }
        if finder != nil, d.reason == .rambling || d.reason == .noThesis, a.wordCount - readWords >= Self.rereadAfter {
            pending = o
            return .verify
        }
        let q = engine.question
        engine = trial
        if d.reason == .dangerous || d.reason == .wrong || d.reason == .wrongNorm, let e = q.fehler.first(where: { $0.einwand == d.text }) {
            // The examiner speaks at once; the grade waits for the second reading.
            let before = recheck
            recheck = Task {
                await before?.value
                if await self.isMisheard(e, q, o.text) { self.engine.dismiss(e.id, in: q.id) }
            }
        }
        startTurn(o)
        return .speak(d)
    }

    /// Lets the model read a running answer. The next `hear` decides with what it found.
    public func verify() async {
        guard let o = pending, !o.finished else { return }
        await read(o.text)
        pending = nil
    }

    public func conclude() async -> Decision? {
        guard let o = pending, o.finished else { return nil }
        await recheck?.value
        recheck = nil
        await read(o.text)
        var a = analysis(o.text)
        for f in a.errors {
            if let e = engine.question.fehler.first(where: { $0.id == f.id }), await isMisheard(e, engine.question, o.text) { a.errors.removeAll { $0.id == f.id } }
        }
        let d = engine.hear(o, analysis: a)
        pending = nil
        startTurn(o)
        return d
    }

    private func isMisheard(_ e: TypicalError, _ q: Question, _ text: String) async -> Bool {
        guard let finder else { return false }
        let check = ErrorCheck(question: q.frage, error: e.text, answer: SpokenForm.forMatching(text))
        do { return try await !within(timeout) { try await finder.advocates(check) } } catch { lastModelError = String(describing: error); return false }
    }

    private func startTurn(_ o: Heard) {
        if Tokens(o.text).words.count >= 4 { if modelAnswered { readByModel += 1 } else { keywordsOnly += 1 } }
        known = []; readWords = 0; modelAnswered = false
    }

    private func analysis(_ text: String) -> Analysis {
        var a = quick.analyze(question: engine.question, text: text)
        for h in known {
            if !a.points.contains(h.id) { a.points.append(h.id) }
            a.lastHit = max(a.lastHit, min(h.wordEnd, a.wordCount))
        }
        return a
    }

    private func read(_ text: String) async {
        let q = engine.question, sheet = PointSheet(question: q, answer: text), words = Tokens(sheet.answer).words.count
        guard let finder, words >= 4 else { return }
        readWords = words
        do {
            let checked = try await within(timeout) { try await sheet.read(with: finder) }
            for h in checked.accepted where !known.contains(where: { $0.id == h.id }) { known.append(h) }
            modelAnswered = true
        } catch { lastModelError = String(describing: error) }
    }
}
