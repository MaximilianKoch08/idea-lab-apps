import AVFoundation
import Foundation
import Observation
import Speech
import UIKit
import VereinsprotokollCore

/// Turns the recording into text on the device. Never falls back to Apple's servers: if German cannot be recognised
/// offline on this device, it says so and the user writes the notes by hand.
@MainActor
@Observable
final class Transcriber {
    private(set) var meetingID: UUID?
    private(set) var isBusy = false
    private(set) var progress: Double = 0
    private(set) var statusText = ""
    private(set) var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    static let unavailableText = "Dieses Gerät kann deutsche Sprache nicht ohne Internet in Text umwandeln. Damit die Aufnahme das Gerät nicht verlässt, gibt es keine Abschrift. Tippen Sie auf die TOPs und schreiben Sie die Notizen selbst; die Aufnahme können Sie sich dabei anhören."

    static let locale = Locale(identifier: "de-DE")

    /// True when German can be recognised on this device without a network.
    static var onDeviceAvailable: Bool {
        guard let r = SFSpeechRecognizer(locale: locale) else { return false }
        return r.supportsOnDeviceRecognition
    }

    /// `onlyFailed`: try again only the pieces that could not be read last time.
    func start(meetingID: UUID, store: Store, onlyFailed: Bool = false) {
        guard !isBusy, let m = store.meeting(meetingID), let rec = m.recording, !rec.audioDeleted else { return }
        let retry: [AudioSpan]? = onlyFailed && !m.untranscribedChunks.isEmpty ? m.untranscribedChunks : nil
        self.meetingID = meetingID
        isBusy = true
        problem = nil
        progress = 0
        statusText = "Abschrift wird vorbereitet …"
        let url = Store.recordingURL(rec.fileName)
        let markers = rec.markers
        task = Task { [weak self] in
            await self?.run(meetingID: meetingID, url: url, markers: markers, knownDuration: rec.duration, store: store,
                            retry: retry)
        }
    }

    func cancel() {
        task?.cancel()
    }

    // MARK: Work

    private func run(meetingID: UUID, url: URL, markers: [AgendaMarker], knownDuration: Double?, store: Store,
                     retry: [AudioSpan]?) async {
        // Keep the screen on: iOS may stop the work when the phone locks itself.
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            isBusy = false
            task = nil
        }
        guard await Transcriber.authorize() else {
            problem = "Die Spracherkennung ist nicht erlaubt. Sie können sie in den Einstellungen des iPhones unter „Vereinsprotokoll“ erlauben."
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Transcriber.locale), recognizer.supportsOnDeviceRecognition else {
            store.edit(meetingID, immediately: true) { $0.transcriptionState = .nichtVerfuegbar }
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            problem = "Die Aufnahmedatei ist nicht mehr auf diesem iPhone."
            return
        }

        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: url)
        } catch {
            problem = "Die Aufnahme lässt sich nicht öffnen (\(error.localizedDescription))."
            return
        }
        let sampleRate = source.processingFormat.sampleRate
        let fileDuration = Double(source.length) / sampleRate
        let duration = min(knownDuration ?? fileDuration, fileDuration)
        let chunks = retry ?? ChunkPlanner.plan(duration: duration, markers: markers, maxLength: 55)
        guard !chunks.isEmpty else {
            problem = "Die Aufnahme ist leer."
            return
        }

        var segments: [TranscriptSegment] = []
        var failed: [AudioSpan] = []
        for (i, chunk) in chunks.enumerated() {
            if Task.isCancelled {
                problem = "Abschrift abgebrochen. Bisher Erkanntes wurde nicht übernommen."
                return
            }
            statusText = "Abschrift: Abschnitt \(i + 1) von \(chunks.count)"
            progress = Double(i) / Double(chunks.count)
            do {
                let piece = try Transcriber.writeChunk(source, start: chunk.start, end: chunk.end, index: i)
                defer { try? FileManager.default.removeItem(at: piece) }
                if let words = try await Transcriber.recognizeAllowingSilence(piece, with: recognizer) {
                    let local = TranscriptBuilder.segments(from: words)
                    segments += TranscriptBuilder.shifted(local, by: chunk.start)
                }
            } catch is CancellationError {
                problem = "Abschrift abgebrochen. Bisher Erkanntes wurde nicht übernommen."
                return
            } catch {
                // One unreadable piece is no reason to stop; it is listed and can be retried on its own.
                failed.append(chunk)
            }
        }
        if let retry {
            progress = 1
            store.edit(meetingID, immediately: true) { m in
                MeetingAnalysis.applyRetry(newSegments: segments, retried: retry, stillFailed: failed, to: &m)
            }
            if !failed.isEmpty {
                problem = "\(failed.count) von \(retry.count) Abschnitten wurden wieder nicht erkannt. Tragen Sie dort bitte selbst nach."
            }
            return
        }
        if segments.isEmpty {
            problem = failed.count == chunks.count
                ? "Die Aufnahme ließ sich nicht in Text umwandeln. Bitte noch einmal versuchen."
                : "In der Aufnahme wurde keine Sprache erkannt. Lag das iPhone weit weg von den Sprechenden?"
            return
        }

        progress = 1
        store.edit(meetingID, immediately: true) { m in
            MeetingAnalysis.apply(transcript: segments, to: &m, failed: failed, chunkCount: chunks.count)
        }

        // Better summaries with Apple's on-device model, where available. The extractive drafts stay otherwise.
        guard Summarizer.isOnDeviceModelAvailable, let m = store.meeting(meetingID) else { return }
        let todo = m.agenda.filter { $0.summarySource == .auszug && !$0.transcriptExcerpt.isEmpty }
        for (k, item) in todo.enumerated() {
            if Task.isCancelled { return }
            statusText = "Zusammenfassung \(k + 1) von \(todo.count): TOP \(item.number)"
            progress = Double(k) / Double(todo.count)
            let result = await Summarizer.summarize(title: item.title, transcript: item.transcriptExcerpt)
            guard result.source == .geraetemodell else { continue }
            store.edit(meetingID) { m in
                guard let i = m.agenda.firstIndex(where: { $0.id == item.id }),
                      m.agenda[i].summarySource == .auszug else { return } // the user started editing meanwhile
                m.agenda[i].notes = result.text
                m.agenda[i].summarySource = .geraetemodell
            }
        }
        store.saveNow()
    }

    // MARK: Speech

    nonisolated static func authorize() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .authorized { return true }
        if status != .notDetermined { return false }
        let result = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        return result == .authorized
    }

    /// Copies one stretch of the recording into a temporary PCM file for the recogniser.
    nonisolated static func writeChunk(_ source: AVAudioFile, start: Double, end: Double, index: Int) throws -> URL {
        let format = source.processingFormat
        let sr = format.sampleRate
        let first = AVAudioFramePosition(start * sr)
        let count = AVAudioFrameCount(max(0, min(Double(source.length - first), (end - start) * sr)))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        source.framePosition = first
        try source.read(into: buffer, frameCount: count)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("abschnitt-\(index).caf")
        try? FileManager.default.removeItem(at: url)
        // The file is closed when `out` goes out of scope at the end of this function.
        let out = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: format.commonFormat,
                                  interleaved: format.isInterleaved)
        try out.write(from: buffer)
        return url
    }

    /// Recognises one file on the device. Nil when nothing was said.
    nonisolated static func recognize(_ url: URL, with recognizer: SFSpeechRecognizer) async throws -> [TimedWord]? {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true // never send audio to a server
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation

        let box = RecognitionBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[TimedWord]?, Error>) in
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        box.finish { cont.resume(returning: Transcriber.words(from: result.bestTranscription)) }
                    } else if let error {
                        box.finish { cont.resume(throwing: error) }
                    }
                }
                box.set(task)
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Like `recognize`, but a piece in which nobody spoke counts as empty, not as failed.
    nonisolated static func recognizeAllowingSilence(_ url: URL, with recognizer: SFSpeechRecognizer) async throws -> [TimedWord]? {
        do {
            return try await recognize(url, with: recognizer)
        } catch {
            let ns = error as NSError
            // kAFAssistantErrorDomain 1110: "No speech detected".
            if ns.domain == "kAFAssistantErrorDomain" && ns.code == 1110 { return nil }
            throw error
        }
    }

    /// Words with their times; each word carries the punctuation that follows it in the formatted text.
    nonisolated static func words(from t: SFTranscription) -> [TimedWord] {
        let full = t.formattedString as NSString
        let segs = t.segments
        var words: [TimedWord] = []
        for (i, s) in segs.enumerated() {
            let start = s.substringRange.location
            let end = i + 1 < segs.count ? segs[i + 1].substringRange.location : full.length
            guard start != NSNotFound, end >= start, end <= full.length else {
                words.append(TimedWord(start: s.timestamp, duration: s.duration, text: s.substring))
                continue
            }
            let text = full.substring(with: NSRange(location: start, length: end - start))
            words.append(TimedWord(start: s.timestamp, duration: s.duration, text: text))
        }
        return words
    }
}

/// Makes sure the continuation is resumed exactly once and the task can be cancelled from outside.
private final class RecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask?
    private var done = false
    private var cancelled = false

    func set(_ t: SFSpeechRecognitionTask) {
        lock.lock()
        task = t
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { t.cancel() }
    }

    func finish(_ resume: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { resume() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let t = task
        lock.unlock()
        t?.cancel()
    }
}
