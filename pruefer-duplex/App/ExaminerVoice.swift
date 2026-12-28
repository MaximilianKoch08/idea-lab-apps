import AVFoundation
import PrueferCore

/// The examiner's voice: Apple's German speech voices, the best one installed.
@MainActor
final class ExaminerVoice: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var waiting: CheckedContinuation<Void, Never>?
    private lazy var voice: AVSpeechSynthesisVoice? = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.language == "de-DE" }
        .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "de-DE")

    override init() { super.init(); synthesizer.delegate = self }

    /// Returns when the sentence is over, when `stop` is called or when the task is cancelled.
    func speak(_ text: String) async {
        stop()
        let u = AVSpeechUtterance(string: SpokenForm.forVoice(text))
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        // The delegate has been seen not to call back when the audio route changes. Then the exam goes on anyway.
        let limit = Task { try await Task.sleep(for: .seconds(6 + Double(text.count) / 8)); self.stop() }
        defer { limit.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                if Task.isCancelled { c.resume(); return }
                waiting = c
                synthesizer.speak(u)
            }
        } onCancel: { Task { @MainActor in self.stop() } }
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        finish()
    }
    private func finish() { waiting?.resume(); waiting = nil }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in self.finish() } }
}
