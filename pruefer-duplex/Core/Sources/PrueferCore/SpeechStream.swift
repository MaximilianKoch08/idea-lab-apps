import Foundation

/// One word from a speech recogniser. Times are seconds on the audio clock.
public struct TimedWord: Codable, Sendable, Equatable {
    public var text: String
    public var start, end: TimeInterval
    public init(_ text: String, start: TimeInterval, end: TimeInterval) { self.text = text; self.start = start; self.end = end }
}

/// The recogniser's current view of everything said so far. Later partials may correct earlier words.
public struct PartialTranscript: Sendable {
    public var words: [TimedWord]
    /// How far the audio has been processed. Moves on during silence.
    public var audioTime: TimeInterval
    public init(words: [TimedWord], audioTime: TimeInterval) { self.words = words; self.audioTime = audioTime }
}

public struct TurnTiming: Codable, Sendable {
    /// Silence that ends an answer. A law answer has thinking pauses of three seconds; whoever is done presses "Fertig".
    /// Longer while almost nothing was said, because people think first.
    public var endSilence: TimeInterval = 4.5
    public var endSilenceShort: TimeInterval = 7
    /// In a noisy room the microphone never gets quiet. Then the words alone decide, this much later.
    public var noisyRoom: TimeInterval = 4
    /// A voice this long after the last word means that words are still on their way, but not for longer than `lag`.
    public var unheard: TimeInterval = 0.4, lag: TimeInterval = 2
    public var shortAnswer = 3
    /// A candidate who never starts gets the next prompt after this time.
    public var noAnswer: TimeInterval = 30
    public init() {}
}

/// Turns the stream of partials into what was said since the examiner last spoke.
public struct TurnTracker: Sendable {
    public var timing: TurnTiming
    public private(set) var turnStart: TimeInterval = 0
    public init(timing: TurnTiming = .init()) { self.timing = timing }

    /// Call when the examiner has finished speaking (or cut in). Words that began earlier belong to the old turn.
    public mutating func beginTurn(at time: TimeInterval) { turnStart = time }

    /// `quietFor`: seconds since the microphone last heard a voice. The recogniser is a moment behind, so its silence alone proves nothing.
    public func observe(_ p: PartialTranscript, finished: Bool = false, quietFor: TimeInterval = .infinity) -> Heard {
        let words = p.words.filter { $0.start >= turnStart }
        guard let first = words.first, let last = words.map(\.end).max() else {
            return Heard(text: "", silence: max(0, p.audioTime - turnStart), finished: finished || p.audioTime - turnStart >= timing.noAnswer)
        }
        let wordless = max(0, p.audioTime - last)
        let wordsPending = p.audioTime - quietFor - last > timing.unheard && quietFor < timing.lag
        let silence = wordsPending ? 0 : min(wordless, quietFor)
        let limit = words.count <= timing.shortAnswer ? timing.endSilenceShort : timing.endSilence
        return Heard(text: words.map(\.text).joined(separator: " "), seconds: max(0, last - first.start), silence: silence, finished: finished || silence >= limit || wordless >= limit + timing.noisyRoom)
    }
}

/// Notices a recogniser that has died: the voice is loud, but no words arrive. Such a turn must never be graded.
public struct HearingCheck: Sendable {
    /// Seconds of voice without a new word: while the answer runs, and when it is about to be graded.
    public var limit: TimeInterval = 6, limitAtEnd: TimeInterval = 2.5
    private var text = "", voicedAtLastWord: TimeInterval = 0
    public init() {}
    /// `voiced`: seconds of voice in this turn. True means: stop and tell the candidate.
    public mutating func isDeaf(text now: String, voiced: TimeInterval, finished: Bool) -> Bool {
        if now != text { text = now; voicedAtLastWord = voiced }
        let lost = voiced - voicedAtLastWord
        return lost >= (finished ? limitAtEnd : limit) || (finished && now.isEmpty && voiced >= 1)
    }
}

/// Connects stream, understanding and engine. While the examiner speaks, the app calls `examinerSpeaks(until:)`.
public actor ExamSession {
    public private(set) var engine: ExamEngine
    private let understanding: any AnswerUnderstanding
    /// Used when the main understanding throws, for example when a cloud model is offline.
    private let fallback: (any AnswerUnderstanding)?
    private var tracker: TurnTracker
    private var newest: TimeInterval = -.infinity

    public init(engine: ExamEngine, understanding: any AnswerUnderstanding, fallback: (any AnswerUnderstanding)? = nil, timing: TurnTiming = .init()) {
        self.engine = engine; self.understanding = understanding; self.fallback = fallback; tracker = TurnTracker(timing: timing)
    }

    public func examinerSpeaks(until time: TimeInterval) { tracker.beginTurn(at: time) }

    /// Returns `.wait` for a slow analysis whose turn is over or which a newer partial has overtaken.
    public func receive(_ p: PartialTranscript, finished: Bool = false) async throws -> Decision {
        let o = tracker.observe(p, finished: finished), turn = engine.state.turn, q = engine.question
        newest = max(newest, p.audioTime)
        let a: Analysis
        do { a = try await understanding.analyze(question: q, text: o.text) }
        catch { guard let fallback else { throw error }; a = try await fallback.analyze(question: q, text: o.text) }
        let overtaken = !o.finished && p.audioTime < newest
        let d = overtaken ? Decision(action: .wait, reason: .staleAnalysis, text: nil, questionID: q.id, turn: engine.state.turn)
                          : engine.hear(o, analysis: a, forTurn: turn)
        // Until the app says how long the examiner speaks, nothing said up to now counts for the new turn.
        if d.text != nil { tracker.beginTurn(at: p.audioTime) }
        return d
    }

    public func result() -> ExamResult { engine.result() }
}
