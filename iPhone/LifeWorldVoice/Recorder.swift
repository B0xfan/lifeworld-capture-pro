// The microphone and Apple's on-device speech engine (SpeechAnalyzer). The audio is also written to a file in
// the app's own folder, kept until the words are safely in the vault, so nothing said is ever lost.
import AVFoundation
import Speech
import FoundationModels

@MainActor final class Recorder: ObservableObject {
    @Published var finished = ""   // settled words
    @Published var guess = ""      // words still being worked out
    @Published var seconds = 0
    var text: String { (finished + " " + guess).trimmingCharacters(in: .whitespaces) }

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var timer: Timer?
    private var file: AVAudioFile?
    private var broke = false              // the speech engine failed part way: the words come from the file instead
    private var watching: [NSObjectProtocol] = []
    var onStopped: (() -> Void)?           // something else took the microphone (a call, Siri, headphones unplugged)

    static func transcriber() async throws -> SpeechTranscriber {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { throw VoiceError.language }
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await req.downloadAndInstall() }
        return t
    }

    // Starts listening; `audio` is where the recording is kept.
    func start(audio: URL) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw VoiceError.microphone }
        finished = ""; guess = ""; seconds = 0; broke = false
        // .measurement is the mode Apple uses for speech recognition (.spokenAudio is for playing podcasts and books).
        try await step("audio setup") {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
        }
        let t = try await step("speech engine") { try await Recorder.transcriber() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else { throw VoiceError.language }
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        input = cont
        let a = SpeechAnalyzer(modules: [t])
        analyzer = a
        results = Task { [weak self] in
            do {
                for try await r in t.results {
                    let w = String(r.text.characters)
                    if r.isFinal { self?.finished += (self?.finished.isEmpty ?? true ? "" : " ") + w.trimmingCharacters(in: .whitespaces); self?.guess = "" }
                    else { self?.guess = w }
                }
            } catch { self?.broke = true }
        }
        try await step("speech engine") { try await a.start(inputSequence: stream) }

        let mic = engine.inputNode.outputFormat(forBus: 0)
        file = try await step("recording file") { try AVAudioFile(forWriting: audio, settings: mic.settings) }
        let convert = Converter(to: format)
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: mic) { [file] buf, _ in
            try? file?.write(from: buf)
            if let b = convert.run(buf) { cont.yield(AnalyzerInput(buffer: b)) }
        }
        engine.prepare()
        try await step("microphone") { try engine.start() }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.seconds += 1 } }
        let nc = NotificationCenter.default
        let ended: @Sendable (Notification) -> Void = { [weak self] n in
            if n.name == AVAudioSession.interruptionNotification,
               (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) != AVAudioSession.InterruptionType.began.rawValue { return }
            Task { @MainActor in self?.onStopped?() }
        }
        watching = [nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main, using: ended),
                    nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main, using: ended)]
    }

    // An error that names the step it came from, so a message on the phone says where starting failed.
    private func step<T>(_ name: String, _ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let e as VoiceError { throw e } catch { throw VoiceError.step(name, error) }
    }

    private func unwatch() {
        for w in watching { NotificationCenter.default.removeObserver(w) }
        watching = []; onStopped = nil
    }

    // Stops and returns all the words; "" when the speech engine failed, so they are worked out from the file.
    func stop() async -> String {
        unwatch()
        timer?.invalidate()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        file = nil  // closes the recording
        input?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await results?.value
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let words = broke ? "" : text
        guess = ""
        return words
    }

    func cancel() async {
        unwatch()
        timer?.invalidate()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        file = nil
        input?.finish()
        try? await analyzer?.cancelAndFinishNow()
        results?.cancel()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        finished = ""; guess = ""
    }

    // Words from a kept recording (a save that failed before its words were worked out).
    static func words(from audio: URL) async throws -> String {
        let t = try await transcriber()
        let a = SpeechAnalyzer(modules: [t])
        let collect = Task { var s = ""; for try await r in t.results where r.isFinal { s += String(r.text.characters) + " " }; return s }
        if let end = try await a.analyzeSequence(from: AVAudioFile(forReading: audio)) { try await a.finalizeAndFinish(through: end) } else { try? await a.cancelAndFinishNow() }
        return try await collect.value.trimmingCharacters(in: .whitespaces)
    }
}

// The microphone's audio in the format the speech engine wants.
private final class Converter: @unchecked Sendable {
    let to: AVAudioFormat
    var conv: AVAudioConverter?
    init(to: AVAudioFormat) { self.to = to }
    func run(_ buf: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buf.format == to { return buf }
        if conv == nil { conv = AVAudioConverter(from: buf.format, to: to) }
        guard let conv, let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * to.sampleRate / buf.format.sampleRate) + 1) else { return nil }
        var given = false, err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return buf
        }
        return err == nil ? out : nil
    }
}

enum VoiceError: LocalizedError {
    case microphone, language, noVault, notVault
    case step(String, Error)
    var errorDescription: String? {
        switch self {
        case .microphone: return "The microphone is off for LifeWorld Voice. Turn it on in Settings › LifeWorld Voice."
        case .language: return "This iPhone's language can't be worked out on the phone yet."
        case .noVault: return "Choose your vault folder first."
        case .notVault: return "That folder isn't an Obsidian vault (it has no .obsidian folder). Choose the vault's own folder."
        case .step(let name, let e): return "Couldn't start listening (\(name)): \(e.localizedDescription)"
        }
    }
}

// Apple's on-device model, asked only when the word rules found no day or to-do word. nil when the model is off.
@Generable struct TodoGuess {
    @Guide(description: "true when the speaker is telling themselves to do something (a to-do), false for a thought, idea or observation")
    var isTodo: Bool
}

func askModelIsTodo(_ words: String) async -> Bool? {
    guard case .available = SystemLanguageModel.default.availability else { return nil }
    let s = LanguageModelSession(instructions: "You sort voice notes into to-dos and plain notes.")
    return try? await s.respond(to: "Voice note: \(words)", generating: TodoGuess.self).content.isTodo
}
