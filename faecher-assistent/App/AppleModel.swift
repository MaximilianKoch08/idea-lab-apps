import Foundation
import FaecherCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model (Foundation Models framework, iOS 26, Apple Intelligence devices: iPhone 15 Pro and
/// newer). Only the model call and its availability live here; passages, instructions, the citation check and the
/// fallback to the notes search are in the core (`GroundedTutor`, tested on Linux).
/// Written on Linux on 21 Dec 2026 and not compiled yet. Built with an SDK before iOS 26 (Xcode 16), `canImport`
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
    static func tutor() -> SubjectTutor? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), OnDeviceGenerator.availability == .available {
            return GroundedTutor(generator: OnDeviceGenerator())
        }
        #endif
        return nil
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

    func generate(instructions: String, prompt: String) async throws -> String {
        // A new session per question: no chat history, so each answer has the whole 4,096-token window.
        // Cancelling the asking task cancels this call (it throws, and the store drops the answer).
        let session = LanguageModelSession(instructions: instructions)
        let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: ContextBudget().answerTokens)
        let response = try await session.respond(to: prompt, options: options)
        return response.content
    }
}
#endif
