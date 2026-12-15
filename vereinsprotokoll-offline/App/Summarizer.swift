import Foundation
import VereinsprotokollCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Summary of one TOP. Uses Apple's on-device language model (iOS 26, Apple Intelligence) when it is there,
/// otherwise the core's extractive summary. No network either way.
/// The `canImport` guard keeps the app building with Xcode 16, whose SDK has no FoundationModels.
enum Summarizer {
    static var isOnDeviceModelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// One line for the settings page.
    static var statusText: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return "Apple Intelligence schreibt auf diesem Gerät einen Entwurf für jeden TOP."
            case .unavailable(.appleIntelligenceNotEnabled):
                return "Apple Intelligence ist ausgeschaltet. Die App übernimmt deshalb die wichtigsten Sätze der Abschrift als Entwurf. Einschalten können Sie es in den Einstellungen des iPhones."
            case .unavailable(.modelNotReady):
                return "Apple Intelligence wird noch geladen. Bis dahin übernimmt die App die wichtigsten Sätze der Abschrift als Entwurf."
            case .unavailable:
                return "Dieses Gerät hat kein Apple Intelligence. Die App übernimmt die wichtigsten Sätze der Abschrift als Entwurf."
            }
        }
        #endif
        return "Die App übernimmt die wichtigsten Sätze der Abschrift als Entwurf. Mit Apple Intelligence (ab iOS 26) schreibt sie zusammenhängende Sätze."
    }

    static func summarize(title: String, transcript: String) async -> (text: String, source: SummarySource) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            do {
                let session = LanguageModelSession(instructions: SummaryPrompt.instructions)
                let response = try await session.respond(to: SummaryPrompt.prompt(title: title, transcript: transcript))
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return (text, .geraetemodell) }
            } catch {
                // Guardrails, context size or a model still loading: fall through to the extractive summary.
            }
        }
        #endif
        return (ExtractiveSummarizer.summarize(transcript, maxSentences: 3), .auszug)
    }
}
