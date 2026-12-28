import Foundation
import PrueferCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model (iOS 26, iPhone 15 Pro and newer with Apple Intelligence). It only says which expected
/// points an answer covers, with a quote, and whether an error found by keywords was really meant. The core checks the quotes and makes every decision.
/// Never run by CI: GitHub's simulators have no model. The own-words test (TrialView) is the check.
enum AppleFinder {
    enum Availability: Equatable { case ready, systemTooOld, deviceTooOld, switchedOff, downloading, noGerman, unknown }

    static var availability: Availability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available: return model.supportsLocale(Locale(identifier: "de_DE")) ? .ready : .noGerman
            case .unavailable(.deviceNotEligible): return .deviceTooOld
            case .unavailable(.appleIntelligenceNotEnabled): return .switchedOff
            case .unavailable(.modelNotReady): return .downloading
            default: return .unknown
            }
        }
        #endif
        return .systemTooOld
    }

    static func make() -> (any PointFinder)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), availability == .ready { return OnDeviceFinder() }
        #endif
        return nil
    }

    /// Loads the model into memory before the first answer needs it.
    static func warmUp() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), availability == .ready { LanguageModelSession(instructions: PointSheet.instructions).prewarm() }
        #endif
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct OnDeviceFinder: PointFinder {
    // Property names and guides go to the model, hence German. Quote before verdict, so the verdict rests on it.
    @Generable
    struct Bogen {
        @Guide(description: "Für jede nummerierte Erwartung genau ein Eintrag, in derselben Reihenfolge")
        var eintraege: [Eintrag]
    }
    @Generable
    struct Eintrag {
        @Guide(description: "Nummer der Erwartung")
        var nummer: Int
        @Guide(description: "Wörtliches Zitat aus der Antwort, zwei bis zwölf Wörter, oder leer")
        var zitat: String
        @Guide(description: "true nur, wenn das Zitat die Erwartung inhaltlich erfüllt")
        var erfuellt: Bool
    }

    func claims(_ sheet: PointSheet) async throws -> [ClaimedPoint] {
        // A new session per answer: no earlier answers in the context window.
        let session = LanguageModelSession(instructions: PointSheet.instructions)
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 700)
        let r = try await session.respond(to: sheet.prompt, generating: Bogen.self, options: options)
        return r.content.eintraege.filter(\.erfuellt).map { ClaimedPoint(number: $0.nummer, quote: $0.zitat) }
    }

    @Generable
    struct Paare {
        @Guide(description: "Für jedes Paar genau ein Eintrag, in derselben Reihenfolge")
        var paare: [Paar]
    }
    @Generable
    struct Paar {
        @Guide(description: "Nummer des Paars")
        var nummer: Int
        @Guide(description: "true nur, wenn der Satz des Prüflings aussagt, was die Erwartung verlangt")
        var stimmtUeberein: Bool
    }
    func supports(_ pairs: [SupportCheck]) async throws -> [Bool] {
        let session = LanguageModelSession(instructions: SupportCheck.instructions)
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 200)
        let r = try await session.respond(to: SupportCheck.prompt(pairs), generating: Paare.self, options: options)
        return pairs.indices.map { i in r.content.paare.contains { $0.nummer == i + 1 && $0.stimmtUeberein } }
    }

    @Generable
    struct Haltung {
        @Guide(description: "true, wenn der Prüfling den Fehler selbst vertritt; false, wenn er ihn ablehnt, einschränkt oder nur erwähnt")
        var vertritt: Bool
    }
    func advocates(_ check: ErrorCheck) async throws -> Bool {
        let session = LanguageModelSession(instructions: ErrorCheck.instructions)
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 40)
        return try await session.respond(to: check.prompt, generating: Haltung.self, options: options).content.vertritt
    }
}
#endif
