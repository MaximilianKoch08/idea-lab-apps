import AVFoundation
import Speech
import PrueferCore

enum SpeechProblem: Error {
    case microphoneDenied, recognitionDenied, noGermanOnDevice
    /// During the exam. None of these answers is graded.
    case recognitionDied, voiceWithoutWords, noSound, nobodyThere
    var text: String {
        switch self {
        case .microphoneDenied: "Kein Zugriff auf das Mikrofon. Sie können tippen oder den Zugriff in den Einstellungen erlauben."
        case .recognitionDenied: "Die Spracherkennung ist nicht erlaubt. Sie können tippen oder sie in den Einstellungen erlauben."
        case .noGermanOnDevice: "Auf diesem Gerät gibt es keine deutsche Spracherkennung ohne Internet. Bitte tippen Sie Ihre Antworten."
        case .recognitionDied: "Die Spracherkennung ist ausgefallen. Diese Antwort wird nicht bewertet."
        case .voiceWithoutWords: "Ich höre Ihre Stimme, aber es kommen keine Wörter an. Diese Antwort wird nicht bewertet."
        case .noSound: "Das Mikrofon liefert keinen Ton mehr. Diese Antwort wird nicht bewertet."
        case .nobodyThere: "Zweimal hintereinander war nichts zu hören. Die zweite Stille wird nicht bewertet."
        }
    }
}

/// Microphone to words. The microphone engine runs for the whole exam, but sound only reaches the recogniser while the
/// gate is open, and the gate is closed whenever the examiner speaks. So the examiner is never transcribed and no echo
/// removal is needed. `clock` counts only the seconds that went in.
@MainActor
final class SpeechInput {
    private let pump = AudioPump()
    private let box = TranscriptBox()
    private var backend: (any Recogniser)?
    private(set) var turnStart: TimeInterval = 0
    private var opened = Date()
    private var observer: (any NSObjectProtocol)?

    /// Permissions, language model and microphone. `progress` gets a line to show while something downloads.
    func prepare(terms: [String], progress: @escaping (String?) -> Void) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw SpeechProblem.microphoneDenied }
        guard await Self.askForRecognition() else { throw SpeechProblem.recognitionDenied }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        if backend == nil { backend = await Self.choose(terms: terms, box: box, progress: progress) }
        progress(nil)
        guard let backend else { throw SpeechProblem.noGermanOnDevice }
        try pump.start(format: backend.format) { [weak backend] in backend?.take($0) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [pump, box] _ in
            do { try pump.reconnect() } catch { box.fail(.noSound) }
        }
    }

    private static func choose(terms: [String], box: TranscriptBox, progress: @escaping (String?) -> Void) async -> (any Recogniser)? {
        if #available(iOS 26.0, *), let r = try? await AnalyzerRecogniser.make(terms: terms, box: box, progress: progress) { return r }
        return LegacyRecogniser(terms: terms, box: box)
    }

    private nonisolated static func askForRecognition() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    /// The candidate has the floor.
    func open() {
        turnStart = pump.clock
        opened = Date()
        backend?.turnBegins(at: turnStart) { [pump] in pump.clock }
        pump.open()
    }
    /// The examiner has the floor.
    func close() {
        pump.close()
        backend?.turnEnds()
    }
    /// After "Antwort beenden": the last word is often still being worked on.
    func settle() async {
        pump.close()
        backend?.turnEnds()
        try? await Task.sleep(for: .milliseconds(600))
    }
    func stop() {
        close()
        pump.stop()
        backend?.stop(); backend = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 0...1, for the line of sound along the table edge.
    var level: Float { pump.level }
    /// Seconds of voice since the candidate got the floor.
    var voiced: TimeInterval { pump.voiced }
    /// Something broke. Checked on every step of the exam, so a dead recogniser is never mistaken for a silent candidate.
    var problem: SpeechProblem? {
        box.failure ?? (Date().timeIntervalSince(opened) > 4 && pump.clock <= turnStart ? .noSound : nil)
    }
    /// Seconds since the voice was last clearly louder than the room.
    var quietFor: TimeInterval { pump.quietFor }
    var transcript: PartialTranscript { PartialTranscript(words: box.words, audioTime: pump.clock) }
}

/// Words arrive on recogniser threads and are read on the main thread.
final class TranscriptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var assembler = TranscriptAssembler()
    var words: [TimedWord] { lock.withLock { assembler.words } }
    private var _failure: SpeechProblem?
    var failure: SpeechProblem? { lock.withLock { _failure } }
    func fail(_ p: SpeechProblem) { lock.withLock { if _failure == nil { _failure = p } } }
    func reset() { lock.withLock { assembler = TranscriptAssembler() } }
    /// The recogniser starts a new request inside the same answer: what it has written so far stays.
    func keep() { lock.withLock { assembler.keep() } }
    func phrase(_ words: [TimedWord], isFinal: Bool) { lock.withLock { assembler.phrase(words, isFinal: isFinal) } }
    func whole(_ texts: [String], at time: TimeInterval) { lock.withLock { assembler.whole(texts, at: time) } }
}

protocol Recogniser: AnyObject {
    /// Nil: takes whatever the microphone gives.
    var format: AVAudioFormat? { get }
    /// Called on the audio thread.
    func take(_ buffer: AVAudioPCMBuffer)
    func turnBegins(at time: TimeInterval, clock: @escaping @Sendable () -> TimeInterval)
    func turnEnds()
    func stop()
}

/// The microphone side. Not on the main actor: the tap runs on an audio thread.
final class AudioPump: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var isOpen = false, seconds: TimeInterval = 0, loud: TimeInterval = 0, floor: Float = 0.01, _level: Float = 0, _voiced: TimeInterval = 0
    private var target: AVAudioFormat?
    private var sink: ((AVAudioPCMBuffer) -> Void)?

    var clock: TimeInterval { lock.withLock { seconds } }
    var level: Float { lock.withLock { isOpen ? _level : 0 } }
    var quietFor: TimeInterval { lock.withLock { seconds - loud } }
    var voiced: TimeInterval { lock.withLock { _voiced } }
    func open() { lock.withLock { isOpen = true; loud = seconds; _voiced = 0 } }
    func close() { lock.withLock { isOpen = false } }

    func start(format: AVAudioFormat?, sink: @escaping (AVAudioPCMBuffer) -> Void) throws {
        target = format; self.sink = sink
        try reconnect()
    }
    /// Also after headphones are plugged in or out: the microphone format may be another one then.
    func reconnect() throws {
        engine.stop()
        let node = engine.inputNode
        node.removeTap(onBus: 0)
        let from = node.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0 else { throw SpeechProblem.microphoneDenied }
        let converter = target.flatMap { $0 == from ? nil : AVAudioConverter(from: from, to: $0) }
        node.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] buffer, _ in self?.handle(buffer, converter) }
        engine.prepare()
        try engine.start()
    }
    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        sink = nil
    }

    private func handle(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter?) {
        let rms = Self.rms(buffer), length = Double(buffer.frameLength) / buffer.format.sampleRate
        let go = lock.withLock { () -> Bool in
            // The room's noise: falls fast, rises slowly.
            floor = rms < floor ? max(0.0005, floor * 0.9 + rms * 0.1) : floor * 0.998 + rms * 0.002
            guard isOpen else { return false }
            seconds += length
            if rms > max(0.006, floor * 3) { loud = seconds; _voiced += length }
            _level = _level * 0.6 + min(1, rms * 9) * 0.4
            return true
        }
        guard go, let out = converter.map({ Self.convert(buffer, $0) }) ?? buffer else { return }
        sink?(out)
    }

    private static func rms(_ b: AVAudioPCMBuffer) -> Float {
        guard let d = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var s: Float = 0
        for i in 0..<Int(b.frameLength) { s += d[i] * d[i] }
        return (s / Float(b.frameLength)).squareRoot()
    }

    private static func convert(_ b: AVAudioPCMBuffer, _ c: AVAudioConverter) -> AVAudioPCMBuffer? {
        let room = AVAudioFrameCount(Double(b.frameLength) * c.outputFormat.sampleRate / c.inputFormat.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: c.outputFormat, frameCapacity: room) else { return nil }
        var given = false, error: NSError?
        c.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return b
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}

/// iOS 26: SpeechAnalyzer with SpeechTranscriber. One running analysis for the whole exam.
@available(iOS 26.0, *)
final class AnalyzerRecogniser: Recogniser, @unchecked Sendable {
    let format: AVAudioFormat?
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let results: Task<Void, Never>
    private let box: TranscriptBox

    static func make(terms: [String], box: TranscriptBox, progress: @escaping (String?) -> Void) async throws -> AnalyzerRecogniser {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "de_DE")) else { throw SpeechProblem.noGermanOnDevice }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            progress("Deutsche Spracherkennung wird einmalig von Apple geladen …")
            try await download.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw SpeechProblem.noGermanOnDevice }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings[.general] = terms
        try? await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let results = Task {
            do { for try await r in transcriber.results { box.phrase(words(r), isFinal: r.isFinal) } } catch {}
            // The results only end when the exam does, or when recognition has died.
            if !Task.isCancelled { box.fail(.recognitionDied) }
        }
        try await analyzer.start(inputSequence: stream)
        return AnalyzerRecogniser(format: format, analyzer: analyzer, input: input, results: results, box: box)
    }

    private init(format: AVAudioFormat, analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, results: Task<Void, Never>, box: TranscriptBox) {
        self.box = box
        self.format = format; self.analyzer = analyzer; self.input = input; self.results = results
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        if case .terminated = input.yield(AnalyzerInput(buffer: buffer)) { box.fail(.recognitionDied) }
    }
    func turnBegins(at time: TimeInterval, clock: @escaping @Sendable () -> TimeInterval) {}
    /// Ends the phrase here, so that the next turn never shares one with this turn.
    func turnEnds() {
        // Not an alarm by itself: there may be nothing to finish yet. If recognition is dead, the results end or no words arrive.
        Task { [analyzer] in try? await analyzer.finalize(through: nil) }
    }
    func stop() {
        results.cancel()
        input.finish()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }

    /// Words with times. A run without its own time (seen in tentative results) gets a share of the phrase's time.
    private static func words(_ r: SpeechTranscriber.Result) -> [TimedWord] {
        var out: [TimedWord] = [], open = false
        for run in r.text.runs {
            let s = String(r.text[run.range].characters), range = run.audioTimeRange ?? r.range
            var parts = TranscriptAssembler.spread(s, from: range.start.seconds, to: range.end.seconds)
            // A run may end inside a word or hold only its full stop.
            if open, let first = parts.first, s.first?.isWhitespace == false, !out.isEmpty {
                out[out.count - 1].text += first.text
                out[out.count - 1].end = first.end
                parts.removeFirst()
            }
            out += parts
            open = s.last?.isWhitespace == false
        }
        return out
    }
}

/// Before iOS 26, or when SpeechTranscriber has no German here. Only ever on the device.
final class LegacyRecogniser: Recogniser, @unchecked Sendable {
    let format: AVAudioFormat? = nil
    private let recogniser: SFSpeechRecognizer
    private let terms: [String]
    private let box: TranscriptBox
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0, turnIsOpen = false, restarts = 0
    private var clock: (@Sendable () -> TimeInterval)?

    init?(terms: [String], box: TranscriptBox) {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "de-DE")), r.supportsOnDeviceRecognition else { return nil }
        recogniser = r; self.terms = terms; self.box = box
    }

    func take(_ buffer: AVAudioPCMBuffer) { lock.withLock { request }?.append(buffer) }

    func turnBegins(at time: TimeInterval, clock: @escaping @Sendable () -> TimeInterval) {
        lock.withLock { turnIsOpen = true; restarts = 0; self.clock = clock }
        box.reset()
        listen()
    }

    private func listen() {
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        r.taskHint = .dictation
        r.contextualStrings = terms
        task?.cancel()
        let (mine, clock) = lock.withLock { () -> (Int, (@Sendable () -> TimeInterval)?) in request = r; generation += 1; return (generation, self.clock) }
        task = recogniser.recognitionTask(with: r) { [weak self] result, error in
            guard let self, self.lock.withLock({ self.generation == mine }) else { return }
            if let result { self.box.whole(result.bestTranscription.formattedString.split(whereSeparator: \.isWhitespace).map(String.init), at: clock?() ?? 0) }
            if error != nil || result?.isFinal == true { DispatchQueue.main.async { self.ended(mine, failed: error != nil) } }
        }
    }

    /// The recogniser stops by itself after a long pause ("no speech") or a long answer. While the candidate has the floor it starts
    /// again and keeps the words; if it keeps failing, the exam is told.
    private func ended(_ mine: Int, failed: Bool) {
        let next = lock.withLock { () -> Bool? in
            guard generation == mine, turnIsOpen else { return nil }
            if failed { restarts += 1 }
            return restarts <= 5
        }
        switch next {
        case true?: box.keep(); listen()
        case false?: box.fail(.recognitionDied)
        case nil: break
        }
    }

    func turnEnds() { lock.withLock { () -> SFSpeechAudioBufferRecognitionRequest? in turnIsOpen = false; return request }?.endAudio() }
    func stop() { lock.withLock { turnIsOpen = false; request = nil; generation += 1 }; task?.cancel(); task = nil }
}
