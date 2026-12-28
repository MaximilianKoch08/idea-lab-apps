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
    /// Silence that ends an answer. Longer while almost nothing was said, because people think first.
    public var endSilence: TimeInterval = 2.5
    public var endSilenceShort: TimeInterval = 4
    public var shortAnswer = 3
    /// A candidate who never starts gets the next prompt after this time.
    public var noAnswer: TimeInterval = 20
    public init() {}
}

/// Turns the stream of partials into what was said since the examiner last spoke.
public struct TurnTracker: Sendable {
    public var timing: TurnTiming
    public private(set) var turnStart: TimeInterval = 0
    public init(timing: TurnTiming = .init()) { self.timing = timing }

    /// Call when the examiner has finished speaking (or cut in). Words that began earlier belong to the old turn.
    public mutating func beginTurn(at time: TimeInterval) { turnStart = time }

    public func observe(_ p: PartialTranscript, finished: Bool = false) -> Observation {
        let words = p.words.filter { $0.start >= turnStart }
        guard let first = words.first, let last = words.map(\.end).max() else {
            return Observation(text: "", silence: max(0, p.audioTime - turnStart), finished: finished || p.audioTime - turnStart >= timing.noAnswer)
        }
        let silence = max(0, p.audioTime - last)
        let limit = words.count <= timing.shortAnswer ? timing.endSilenceShort : timing.endSilence
        return Observation(text: words.map(\.text).joined(separator: " "), seconds: max(0, last - first.start), silence: silence, finished: finished || silence >= limit)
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
