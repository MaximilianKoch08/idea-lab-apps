import Foundation

/// What a generator returns: sentences with passage numbers (guided generation), or plain text with "[1]" markers.
public enum GeneratedAnswer: Equatable, Sendable {
    case sentences([GroundedSentence])
    case text(String)
}

/// Writes an answer from instructions and a prompt. On the phone: Apple's on-device model (app layer);
/// in tests: a fake.
public protocol TextGenerator: Sendable {
    func generate(instructions: String, prompt: String) async throws -> GeneratedAnswer
}

/// What happened to one model answer. For tests and debug builds: it contains the student's notes and question,
/// so a release build must never write it anywhere.
public struct ModelDiagnosis: Sendable {
    public enum Outcome: Sendable {
        case failed(String)
        case checked(GeneratedAnswer, GroundedAnswer.Verdict)
    }
    public var question: String
    public var outcome: Outcome

    public var report: String {
        switch outcome {
        case let .failed(e): return "question: \(question)\noutcome: generation error\nerror: \(e)"
        case let .checked(raw, verdict): return "question: \(question)\noutcome: answer checked\nraw: \(raw)\nverdict: \(verdict)"
        }
    }
}

/// The model tutor: dates from the deadlines (never the model), everything else from the best passages of the
/// notes, written by the model, every sentence checked. Whatever fails the check falls back to the notes search.
public struct GroundedTutor: SubjectTutor {
    public var generator: any TextGenerator
    public var budget: ContextBudget
    public var diagnose: (@Sendable (ModelDiagnosis) -> Void)?
    /// The question before this one, when this one leans on it (`FollowUp.context`).
    public var previousQuestion: String?

    public init(generator: any TextGenerator, budget: ContextBudget = ContextBudget(), previousQuestion: String? = nil,
                diagnose: (@Sendable (ModelDiagnosis) -> Void)? = nil) {
        self.previousQuestion = previousQuestion
        self.generator = generator
        self.budget = budget
        self.diagnose = diagnose
    }

    public func reply(to question: String, subject: Subject, notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply {
        let search = NotesSearchTutor(previousQuestion: previousQuestion)
        func fallback(_ origin: ReplyOrigin) async -> TutorReply {
            var r = await search.reply(to: question, subject: subject, notes: notes, deadlines: deadlines, now: now)
            r.origin = r.sources.isEmpty ? .notes : origin
            return r
        }
        guard DateQuestion.classify(question) != .dates,
              let prompt = GroundedPrompt.make(question: question, previousQuestion: previousQuestion, subjectName: subject.name, notes: notes, budget: budget)
        else { return await fallback(.notes) }

        let raw: GeneratedAnswer
        do {
            raw = try await generator.generate(instructions: prompt.instructions, prompt: prompt.prompt)
        } catch {
            diagnose?(ModelDiagnosis(question: question, outcome: .failed("\(type(of: error)): \(String(reflecting: error))")))
            return await fallback(.notesAfterModelError)
        }
        let verdict: GroundedAnswer.Verdict
        switch raw {
        case let .sentences(s):
            verdict = GroundedAnswer.check(s.map { GroundedSentence(text: GroundedTutor.plainText($0.text), passages: $0.passages, startsLine: $0.startsLine) },
                                           prompt: prompt)
        case let .text(t): verdict = GroundedAnswer.check(GroundedTutor.plainText(t), prompt: prompt)
        }
        diagnose?(ModelDiagnosis(question: question, outcome: .checked(raw, verdict)))
        switch verdict {
        case let .grounded(text, sources, quotes, dropped):
            let note = dropped.isEmpty ? "" : dropped.count == 1
                ? "\n\n(Ein Satz ohne Beleg in deinen Notizen wurde weggelassen.)"
                : "\n\n(\(dropped.count) Sätze ohne Beleg in deinen Notizen wurden weggelassen.)"
            return TutorReply(text: text + note, sources: sources, quotes: quotes, origin: .model)
        case .notCovered:
            if DateQuestion.classify(question) == .maybeDates { return await fallback(.notes) }
            return search.notesReply(to: question, subject: subject, notes: notes,
                                     intro: "Die Antwort steht so nicht in deinen Notizen. Am nächsten kommt das hier:")
        case .rejected:
            return await fallback(.notesAfterModel)
        }
    }
}

extension GroundedTutor {
    /// The chat shows plain text: Markdown emphasis and heading marks the model adds anyway would show as "**".
    static func plainText(_ s: String) -> String {
        s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .components(separatedBy: "\n")
            .map { line in
                let t = line.drop { $0 == " " }
                guard t.first == "#" else { return line }
                return String(t.drop { $0 == "#" }.drop { $0 == " " })
            }
            .joined(separator: "\n")
    }
}

/// Whether the on-device model can answer, in words for the student.
public enum ModelAvailability: Equatable, Sendable {
    case available
    /// Built with an SDK without the Foundation Models framework (Xcode before 26).
    case notInThisBuild
    case systemTooOld
    case deviceNotEligible
    case appleIntelligenceOff
    /// Downloading, or not ready for other system reasons.
    case modelNotReady
    case languageNotSupported
    case unknown

    /// Nothing the student can do about it on this phone: the switch is not offered.
    public var isPermanent: Bool {
        self == .notInThisBuild || self == .systemTooOld || self == .deviceNotEligible
    }

    public var explanation: String {
        switch self {
        case .available:
            return "Bereit. Die Antworten entstehen auf deinem Gerät, deine Notizen gehen nicht ins Internet."
        case .notInThisBuild:
            return "Diese Version der App kann Apple Intelligence noch nicht nutzen."
        case .systemTooOld:
            return "Dafür braucht dein Gerät iOS oder iPadOS 26. Bis dahin antwortet die Suche in deinen Notizen."
        case .deviceNotEligible:
            return "Dein Gerät unterstützt Apple Intelligence nicht (beim iPhone erst ab dem 15 Pro). Die Antworten kommen weiter aus der Suche in deinen Notizen."
        case .appleIntelligenceOff:
            return "Apple Intelligence ist ausgeschaltet. Du kannst es in den Einstellungen unter „Apple Intelligence & Siri“ einschalten. Bis dahin antwortet die Suche."
        case .modelNotReady:
            return "Apple Intelligence wird noch geladen. Das kann eine Weile dauern, am besten im WLAN und am Ladekabel. Bis dahin antwortet die Suche."
        case .languageNotSupported:
            return "Apple Intelligence kann auf deinem Gerät noch kein Deutsch. Bis dahin antwortet die Suche."
        case .unknown:
            return "Apple Intelligence ist gerade nicht verfügbar. Bis dahin antwortet die Suche."
        }
    }
}
