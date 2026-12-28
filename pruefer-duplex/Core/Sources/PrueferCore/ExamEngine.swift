import Foundation

public struct ExamRules: Codable, Sendable {
    /// Words the candidate gets to negate or correct themselves before the examiner cuts in.
    public var graceWords = 4
    public var graceSilence: TimeInterval = 0.9
    public var rambleWords = 32, rambleTail = 12
    public var rambleFactor = 1.6
    public var maxSeconds: TimeInterval = 75, maxSecondsTail = 8
    public var wordsBetweenInterruptions = 8
    public var maxInterruptions = 2, maxFollowUps = 2
    public var helpedValue = 0.6, admittedShare = 0.4, rambleDeduction = 0.05
    public var strong = 0.8, weak = 0.4, deepenFrom = 0.6
    public init() {}
}

/// Everything heard since the examiner last spoke.
/// (Not called Observation: that name belongs to Apple's framework.)
public struct Heard: Sendable {
    public var text: String
    public var seconds: TimeInterval
    public var silence: TimeInterval
    public var finished: Bool
    public init(text: String, seconds: TimeInterval = 0, silence: TimeInterval = 0, finished: Bool) {
        self.text = text; self.seconds = seconds; self.silence = silence; self.finished = finished
    }
}

public struct Decision: Sendable, Equatable {
    public enum Action: String, Codable, Sendable { case wait, interrupt, followUp, next, end }
    public let action: Action
    public let reason: Reason?
    /// What the examiner says. Nil while waiting.
    public let text: String?
    public let questionID: String
    public let turn: Int
}

public enum Reason: Codable, Sendable, Equatable {
    case dangerous, wrongNorm, wrong, noThesis, rambling
    case gap(String), deepening(String)
    case nextQuestion, strongBranch, weakBranch, staleAnalysis
}

public struct ExamState: Codable, Sendable {
    public struct PointState: Codable, Sendable { public var helped: Bool }
    public struct ErrorState: Codable, Sendable { public var challenged = false, handled = false, admitted = false }
    public struct Interruption: Codable, Sendable, Equatable { public var questionID: String; public var reason: Reason; public var afterWords: Int }
    public struct Turn: Codable, Sendable { public var examiner, candidate: String; public var words: Int; public var seconds: TimeInterval }
    public struct Record: Codable, Sendable {
        public var questionID: String
        public var points: [String: PointState] = [:]
        public var errors: [String: ErrorState] = [:]
        public var interruptions: [Interruption] = []
        public var followUps = 0
        public var asked: [String] = []
        public var turns: [Turn] = []
        public var missedThesis = false
        public var share = 0.0
    }
    /// Counts up whenever the examiner speaks. An analysis of an older turn is ignored.
    public var turn = 1
    public var ended = false
    public var spoken: String
    public var current: Record
    public var finished: [Record] = []
}

/// The fixed half: decides wait, interrupt, follow up or next. A value type without clocks, audio or models.
public struct ExamEngine: Sendable {
    public let examCase: ExamCase
    public let rules: ExamRules
    public private(set) var state: ExamState

    public enum CaseError: Error { case unknownQuestion(String) }

    public init(_ examCase: ExamCase, rules: ExamRules = .init(), state: ExamState? = nil) throws {
        guard let first = examCase.question(examCase.start) else { throw CaseError.unknownQuestion(examCase.start) }
        for id in examCase.fragen.flatMap(\.weiter).compactMap(\.zu) where examCase.question(id) == nil { throw CaseError.unknownQuestion(id) }
        for id in [state?.current.questionID].compactMap({ $0 }) + (state?.finished.map(\.questionID) ?? []) where examCase.question(id) == nil { throw CaseError.unknownQuestion(id) }
        self.examCase = examCase; self.rules = rules
        self.state = state ?? ExamState(spoken: first.frage, current: .init(questionID: first.id))
    }

    public var question: Question { examCase.question(state.current.questionID)! }

    public mutating func hear(_ o: Heard, analysis a: Analysis, forTurn turn: Int? = nil) -> Decision {
        if state.ended { return decide(.end) }
        if let turn, turn != state.turn { return decide(.wait, .staleAnalysis) }
        let q = question
        return o.finished ? answerFinished(o, a, q) : answerRunning(o, a, q)
    }

    private mutating func answerRunning(_ o: Heard, _ a: Analysis, _ q: Question) -> Decision {
        let r = state.current
        let new = a.errors.filter { !$0.held }.compactMap { f in r.errors[f.id] == nil ? q.fehler.first { $0.id == f.id }.map { (found: f, error: $0) } : nil }
        // Dangerous steps come first and do not count towards the limit.
        if let d = new.first(where: { $0.error.art == .gefaehrlich }),
           d.found.clauseEnded || a.wordCount >= d.found.wordEnd + rules.graceWords || o.silence >= rules.graceSilence {
            return interrupt(.dangerous, d.error.einwand, o, a, q, error: d.error.id)
        }
        guard r.interruptions.count < rules.maxInterruptions,
              r.interruptions.isEmpty || a.wordCount >= rules.wordsBetweenInterruptions else { return decide(.wait) }
        if let n = new.first(where: { a.wordCount >= $0.found.wordEnd + rules.graceWords || o.silence >= rules.graceSilence }) {
            return interrupt(n.error.art == .falscheNorm ? .wrongNorm : .wrong, n.error.einwand, o, a, q, error: n.error.id)
        }
        if let t = q.obersatz, r.turns.isEmpty, !a.hasThesis, a.points.isEmpty, a.wordCount >= t.abWoertern, !was(.noThesis) {
            return interrupt(.noThesis, t.einwand, o, a, q)
        }
        let empty = a.wordCount - a.lastHit
        if !was(.rambling), empty >= rules.rambleWords
            || (Double(a.wordCount) > Double(q.maxWoerter) * rules.rambleFactor && empty >= rules.rambleTail)
            || (o.seconds > rules.maxSeconds && empty >= rules.maxSecondsTail) {
            let open = q.nachfragen.first { !a.points.contains($0.fehlt) && r.points[$0.fehlt] == nil }
            return interrupt(.rambling, "Ich unterbreche Sie. Kommen Sie zum Punkt. " + (open?.text ?? "Ihr Ergebnis in einem Satz?"), o, a, q)
        }
        return decide(.wait)
    }

    private mutating func answerFinished(_ o: Heard, _ a: Analysis, _ q: Question) -> Decision {
        book(o, a, q)
        if let e = q.fehler.first(where: { state.current.errors[$0.id].map { !$0.challenged } ?? false }) {
            state.current.errors[e.id]!.challenged = true
            return say(.followUp, e.art == .gefaehrlich ? .dangerous : .wrong, e.einwand)
        }
        let open = q.nachfragen.filter { state.current.points[$0.fehlt] == nil && !state.current.asked.contains($0.fehlt) }
        let required = Set(q.punkte.filter(\.isRequired).map(\.id))
        if state.current.followUps < rules.maxFollowUps, let gap = open.first(where: { required.contains($0.fehlt) }) {
            return follow(gap, .gap(gap.fehlt))
        }
        if state.current.followUps == 0, let deeper = open.first, share(state.current, q) >= rules.deepenFrom {
            return follow(deeper, .deepening(deeper.fehlt))
        }
        return moveOn(q)
    }

    private mutating func follow(_ f: FollowUp, _ reason: Reason) -> Decision {
        state.current.followUps += 1; state.current.asked.append(f.fehlt)
        return say(.followUp, reason, f.text)
    }

    private func was(_ reason: Reason) -> Bool { state.current.interruptions.contains { $0.reason == reason } }

    private func decide(_ action: Decision.Action, _ reason: Reason? = nil, _ text: String? = nil) -> Decision {
        Decision(action: action, reason: reason, text: text, questionID: state.current.questionID, turn: state.turn)
    }

    private mutating func say(_ action: Decision.Action, _ reason: Reason, _ text: String) -> Decision {
        state.spoken = text
        return decide(action, reason, text)
    }

    private mutating func interrupt(_ reason: Reason, _ text: String, _ o: Heard, _ a: Analysis, _ q: Question, error: String? = nil) -> Decision {
        book(o, a, q)
        if let error { state.current.errors[error]!.challenged = true }
        state.current.interruptions.append(.init(questionID: q.id, reason: reason, afterWords: a.wordCount))
        return say(.interrupt, reason, text)
    }

    private mutating func book(_ o: Heard, _ a: Analysis, _ q: Question) {
        let points = a.points.filter { id in q.punkte.contains { $0.id == id } }
        let errors = a.errors.map(\.id).filter { id in q.fehler.contains { $0.id == id } }
        // A challenged error counts as admitted if the next turn takes it back, or brings something new and does not repeat it.
        for (id, e) in state.current.errors where e.challenged && !e.handled {
            state.current.errors[id]!.handled = true
            state.current.errors[id]!.admitted = !errors.contains(id) && (!points.isEmpty || a.retracted.contains(id))
        }
        for id in errors {
            if state.current.errors[id] == nil { state.current.errors[id] = .init() } else { state.current.errors[id]!.admitted = false }
        }
        for id in points where state.current.points[id] == nil {
            state.current.points[id] = .init(helped: state.current.asked.contains(id))
        }
        if !a.hasThesis && state.current.turns.isEmpty { state.current.missedThesis = true }
        state.current.turns.append(.init(examiner: state.spoken, candidate: o.text, words: a.wordCount, seconds: o.seconds))
        state.turn += 1
    }

    /// A closer reading showed that the candidate never said this. The interruption stays in the record, the error does not.
    mutating func dismiss(_ error: String, in questionID: String) {
        if state.current.questionID == questionID { state.current.errors[error] = nil; return }
        guard let i = state.finished.lastIndex(where: { $0.questionID == questionID }), let q = examCase.question(questionID) else { return }
        state.finished[i].errors[error] = nil
        state.finished[i].share = share(state.finished[i], q)
    }

    /// Share of the expected points reached in one question, 0...1.
    func share(_ r: ExamState.Record, _ q: Question) -> Double {
        let all = q.punkte.reduce(0) { $0 + $1.gewicht }
        var s = q.punkte.reduce(0) { $0 + (r.points[$1.id].map { p in p.helped ? rules.helpedValue : 1 } ?? 0) * $1.gewicht } / all
        for e in q.fehler { if let x = r.errors[e.id] { s -= e.abzug * (x.admitted ? rules.admittedShare : 1) } }
        if r.interruptions.contains(where: { $0.reason == .rambling }) { s -= rules.rambleDeduction }
        if r.missedThesis, r.interruptions.contains(where: { $0.reason == .noThesis }) { s -= rules.rambleDeduction }
        return max(0, min(1, s))
    }

    private mutating func moveOn(_ q: Question) -> Decision {
        let s = share(state.current, q)
        state.current.share = s
        state.finished.append(state.current)
        let b = q.weiter.first { $0.wenn == nil || ($0.wenn == .stark && s >= rules.strong) || ($0.wenn == .schwach && s < rules.weak) }
        guard let id = b?.zu, let next = examCase.question(id) else {
            state.ended = true
            return decide(.end, nil, "Danke, das genügt mir. Die Prüfung ist beendet.")
        }
        state.current = .init(questionID: id)
        return say(.next, b?.wenn == .stark ? .strongBranch : b?.wenn == .schwach ? .weakBranch : .nextQuestion, next.frage)
    }
}
