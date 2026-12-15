import AVFoundation
import Foundation
import Observation
import UIKit

/// Records the meeting to a CAF file with linear PCM (16 kHz, 16 bit, mono, about 115 MB an hour). PCM in CAF stays
/// readable when the app is killed mid-recording (an AAC .m4a would not: its index is written only on stop).
/// Keeps running with the screen locked (audio background mode).
@MainActor
@Observable
final class Recorder {
    enum State: Equatable {
        case idle
        case recording
        case paused
        case finished
    }

    private(set) var state: State = .idle
    /// Seconds of audio in the file (pauses not counted).
    private(set) var elapsed: Double = 0
    /// 0…1, for a calm level bar that shows the microphone hears something.
    private(set) var level: Double = 0
    /// Set when something went wrong or the system interrupted the recording.
    var notice: String?
    private(set) var isDemo = false

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var interruptedAt: Date?
    /// Called when recording goes on after an interruption: position in the file and how long it was stopped.
    @ObservationIgnored var onResumeAfterInterruption: ((_ atSeconds: Double, _ pausedSeconds: Double?) -> Void)?

    /// Where the file of the current recording is.
    private(set) var fileURL: URL?

    var isActive: Bool { state == .recording || state == .paused }

    /// Position in the file right now; used for the TOP markers.
    var currentTime: Double { recorder?.currentTime ?? elapsed }

    // MARK: Permission

    static var permissionDenied: Bool { AVAudioApplication.shared.recordPermission == .denied }

    static func requestPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in cont.resume(returning: granted) }
        }
    }

    // MARK: Control

    func start(url: URL) async -> Bool {
        guard await Recorder.requestPermission() else {
            notice = "Die App darf das Mikrofon nicht benutzen. Sie können das in den Einstellungen des iPhones unter „Vereinsprotokoll“ erlauben."
            return false
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default, options: [])
            try session.setActive(true)
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            guard r.prepareToRecord(), r.record() else {
                notice = "Die Aufnahme ließ sich nicht starten. Ist das Mikrofon gerade von einer anderen App belegt?"
                return false
            }
            recorder = r
            fileURL = url
            state = .recording
            notice = nil
            interruptedAt = nil
            // The screen stays on so the elapsed time and the current TOP are visible; locking still works.
            UIApplication.shared.isIdleTimerDisabled = true
            observeInterruptions()
            startTicker()
            return true
        } catch {
            notice = "Die Aufnahme ließ sich nicht starten (\(error.localizedDescription))."
            return false
        }
    }

    func pause() {
        guard state == .recording else { return }
        recorder?.pause()
        elapsed = recorder?.currentTime ?? elapsed
        state = .paused
    }

    func resume() {
        guard state == .paused else { return }
        if isDemo { state = .recording; return }
        try? AVAudioSession.sharedInstance().setActive(true)
        if recorder?.record() == true {
            state = .recording
            notice = nil
            if let since = interruptedAt {
                interruptedAt = nil
                let paused = Date().timeIntervalSince(since)
                onResumeAfterInterruption?(recorder?.currentTime ?? elapsed, paused)
            }
        } else {
            notice = "Die Aufnahme ließ sich nicht fortsetzen. Beenden Sie sie und starten Sie eine neue."
        }
    }

    /// Stops and returns the length of the recording in seconds.
    @discardableResult
    func stop() -> Double {
        let duration = recorder?.currentTime ?? elapsed
        elapsed = duration
        recorder?.stop()
        recorder = nil
        ticker?.cancel()
        ticker = nil
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o) }
        interruptionObserver = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        state = .finished
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
        return duration
    }

    /// Screenshot scene: looks like a running recording, touches no microphone.
    func showDemo(elapsed: Double) {
        isDemo = true
        self.elapsed = elapsed
        level = 0.42
        state = .recording
    }

    // MARK: Internals

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func tick() {
        guard let r = recorder else { return }
        if state == .recording {
            elapsed = r.currentTime
            r.updateMeters()
            let db = Double(r.averagePower(forChannel: 0))
            // -50 dB and quieter shows as empty, 0 dB as full.
            level = max(0, min(1, (db + 50) / 50))
        } else {
            level = 0
        }
    }

    private func observeInterruptions() {
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o) }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            Task { @MainActor in
                self?.handleInterruption(began: type == .began, ended: type == .ended, shouldResume: shouldResume)
            }
        }
    }

    private func handleInterruption(began: Bool, ended: Bool, shouldResume: Bool) {
        if began, state == .recording {
            // The system paused the recorder (phone call, alarm).
            elapsed = recorder?.currentTime ?? elapsed
            state = .paused
            interruptedAt = Date()
            notice = "Die Aufnahme ist unterbrochen, zum Beispiel durch einen Anruf. Danach läuft sie meist von selbst weiter, sonst tippen Sie auf „Weiter“."
        } else if ended, state == .paused, interruptedAt != nil {
            if shouldResume {
                resume()
                if state == .recording {
                    notice = "Die Aufnahme war unterbrochen und läuft wieder. Die Lücke ist auf der Seite der Versammlung vermerkt."
                }
            } else {
                notice = "Die Aufnahme ist unterbrochen. Tippen Sie auf „Weiter“, um fortzusetzen."
            }
        }
    }
}

/// Plays the recording from a given point, to listen to a TOP again while writing its text.
@MainActor
@Observable
final class Player {
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var end: Double?

    func play(url: URL, from start: Double, until end: Double?) {
        do {
            if player?.url != url {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
                player = try AVAudioPlayer(contentsOf: url)
            }
            player?.currentTime = start
            self.end = end
            player?.play()
            isPlaying = true
            ticker?.cancel()
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    self?.tick()
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        } catch {
            isPlaying = false
        }
    }

    func stop() {
        player?.pause()
        isPlaying = false
        ticker?.cancel()
        ticker = nil
    }

    private func tick() {
        guard let p = player else { return }
        position = p.currentTime
        if !p.isPlaying || (end.map { p.currentTime >= $0 } ?? false) { stop() }
    }
}
