import Foundation

/// Writes an answer from instructions and a prompt. On the phone: Apple's on-device model (app layer);
/// in tests: a fake.
public protocol TextGenerator: Sendable {
    func generate(instructions: String, prompt: String) async throws -> String
}

/// The model tutor: dates from the deadlines (never the model), everything else from the best passages of the
/// notes, written by the model, its citations checked. Whatever fails the check falls back to the notes search.
public struct GroundedTutor: SubjectTutor {
    public var generator: any TextGenerator
    public var budget: ContextBudget

    public init(generator: any TextGenerator, budget: ContextBudget = ContextBudget()) {
        self.generator = generator
        self.budget = budget
    }

    public func reply(to question: String, subject: Subject, notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply {
        let search = NotesSearchTutor()
        func fallback(_ origin: ReplyOrigin) async -> TutorReply {
            var r = await search.reply(to: question, subject: subject, notes: notes, deadlines: deadlines, now: now)
            r.origin = r.sources.isEmpty ? .notes : origin
            return r
        }
        guard DateQuestion.classify(question) != .dates,
              let prompt = GroundedPrompt.make(question: question, subjectName: subject.name, notes: notes, budget: budget)
        else { return await fallback(.notes) }

        let raw: String
        do {
            raw = try await generator.generate(instructions: prompt.instructions, prompt: prompt.prompt)
        } catch {
            return await fallback(.notesAfterModel)
        }
        switch GroundedAnswer.check(raw, prompt: prompt) {
        case let .grounded(text, sources, uncited):
            let plain = GroundedTutor.plainText(text)
            let flagged = uncited > 0 ? plain + "\n\n(Nicht jeder Satz hat eine Quelle. Prüf ihn in deinen Notizen.)" : plain
            return TutorReply(text: flagged, sources: sources, origin: .model)
        case .notCovered:
            if DateQuestion.classify(question) == .maybeDates { return await fallback(.notes) }
            let near = search.notesReply(to: question, subject: subject, notes: notes,
                                         intro: "Die Antwort steht so nicht in deinen Notizen. Am nächsten kommt das hier:")
            return near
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
