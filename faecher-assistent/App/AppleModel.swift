import Foundation
import FaecherCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model (Foundation Models framework, iOS 26, Apple Intelligence devices: iPhone 15 Pro and
/// newer). Only the model call and its availability live here; passages, instructions, the citation check and the
/// fallback to the notes search are in the core (`GroundedTutor`, tested on Linux).
/// Built with an SDK before iOS 26 (Xcode 16), `canImport`
/// is false and the app compiles without it: availability is then `.notInThisBuild`.
enum AppleModel {
    /// The system model is Observable: a SwiftUI body that reads this updates when the download finishes.
    static var availability: ModelAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return OnDeviceGenerator.availability }
        return .systemTooOld
        #else
        return .notInThisBuild
        #endif
    }

    /// The model tutor, or nil when the model can't answer right now (the store then uses the notes search).
    static func tutor(previousQuestion: String? = nil, diagnose: (@Sendable (ModelDiagnosis) -> Void)? = nil) -> SubjectTutor? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), OnDeviceGenerator.availability == .available {
            return GroundedTutor(generator: OnDeviceGenerator(), previousQuestion: previousQuestion, diagnose: diagnose)
        }
        #endif
        return nil
    }

    /// Which Moodle course is which subject, for names the app itself does not recognise. Empty when the model can't say.
    static func matchCourses(_ courses: [MoodleCourse], _ subjects: [Subject]) async -> [Int: UUID] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), OnDeviceGenerator.availability == .available {
            let session = LanguageModelSession(instructions: CourseMatcher.instructions)
            let some = Array(courses.prefix(20))
            guard let r = try? await session.respond(to: CourseMatcher.prompt(some, subjects), generating: OnDeviceGenerator.Kurse.self, options: GenerationOptions(temperature: 0, maximumResponseTokens: 600)) else { return [:] }
            return CourseMatcher.read(r.content.paare.map { "\($0.kurs)=\($0.fach)" }.joined(separator: "\n"), some, subjects)
        }
        #endif
        return [:]
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct OnDeviceGenerator: TextGenerator {
    static var availability: ModelAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return model.supportsLocale(Locale(identifier: "de_DE")) ? .available : .languageNotSupported
        case .unavailable(.deviceNotEligible):
            return .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled):
            return .appleIntelligenceOff
        case .unavailable(.modelNotReady):
            return .modelNotReady
        case .unavailable:
            return .unknown
        @unknown default:
            return .unknown
        }
    }

    /// Guided generation: the model fills this in, so the passage numbers can't get lost in the text. The property
    /// names and guides go to the model, hence German.
    @Generable
    struct Antwort {
        @Guide(description: "Die Antwort, Satz für Satz, höchstens acht Sätze")
        var saetze: [Satz]
    }

    @Generable
    struct Satz {
        @Guide(description: "Ein einzelner vollständiger Satz, ohne Nummern in Klammern")
        var text: String
        @Guide(description: "Nummern der Stellen, aus denen dieser Satz stammt")
        var stellen: [Int]
    }

    @Generable
    struct Suchwoerter {
        @Guide(description: "Ein bis fünf einzelne Suchwörter, die nicht in der Frage stehen")
        var woerter: [String]
    }

    @Generable
    struct Kurse {
        @Guide(description: "Ein Eintrag für jeden Kurs")
        var paare: [Paar]
    }

    @Generable
    struct Paar {
        @Guide(description: "Nummer des Kurses")
        var kurs: Int
        @Guide(description: "Nummer des Fachs, 0 wenn keines passt")
        var fach: Int
    }

    func searchWords(instructions: String, prompt: String) async throws -> [String] {
        let session = LanguageModelSession(instructions: instructions)
        return try await session.respond(to: prompt, generating: Suchwoerter.self, options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 120)).content.woerter
    }

    func generate(instructions: String, prompt: String) async throws -> GeneratedAnswer {
        // A new session per question: no chat history, so each answer has the whole 4,096-token window.
        // Cancelling the asking task cancels this call (it throws, and the store drops the answer).
        let session = LanguageModelSession(instructions: instructions)
        let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: ContextBudget().answerTokens)
        let response = try await session.respond(to: prompt, generating: Antwort.self, options: options)
        return .sentences(response.content.saetze.map { GroundedSentence(text: $0.text, passages: $0.stellen) })
    }
}
#endif

#if DEBUG
/// Debug builds only, and only for the screenshot scene "ask" with the sample notes: writes what the model did into
/// Documents/model-diagnosis.txt, which the CI prints. A student's notes never end up in a log.
enum ModelLog {
    static func write(_ line: String) {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("model-diagnosis.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n---\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Does the model answer anything at all here, without our instructions and schema?
    static func probe() async {
        write("availability: \(AppleModel.availability)")
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return }
        do {
            let r = try await LanguageModelSession().respond(to: "Nenne eine Farbe.")
            write("probe answer: \(r.content)")
        } catch {
            write("probe error: \(type(of: error)): \(String(reflecting: error))")
        }
        #endif
    }
}
#endif
