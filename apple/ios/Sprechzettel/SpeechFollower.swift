import AVFoundation
import Speech
#if os(macOS)
import CoreAudio
#endif
import PrompterCore

/// Hört zu und meldet die zuletzt gesprochenen Wörter.
/// Audio kommt entweder von der Kamera-Aufnahme (append) oder vom eigenen Mikrofon (Lesemodus).
final class SpeechFollower: @unchecked Sendable {
    private let lock = NSLock()
    private let recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var audioEngine: AVAudioEngine?
    private var restartTimer: Timer?
    private var onWords: (([String]) -> Void)?
    private var vocabulary: [String] = []
    private var isActive = false
    private var loggedConversionFailure = false
#if os(macOS)
    /// Gewähltes Mikrofon; nil = Standard des Systems.
    var deviceUID: String?
#endif

    init() {
        let swiss = Locale(identifier: "de-CH")
        let supported = SFSpeechRecognizer.supportedLocales().contains { $0.identifier == swiss.identifier }
        recognizer = SFSpeechRecognizer(locale: supported ? swiss : Locale(identifier: "de-DE"))
    }

    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// Start, wenn das Audio von der Kamera-Aufnahme kommt. Auf dem Main-Thread aufrufen.
    func start(vocabulary: [String], onWords: @escaping ([String]) -> Void) {
        stop()
        self.vocabulary = vocabulary
        self.onWords = onWords
        isActive = true
        beginTask()
        // Apple begrenzt eine Erkennung auf etwa eine Minute, darum regelmässig neu starten.
        restartTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: true) { [weak self] _ in self?.restartTask() }
    }

    /// Start im Lesemodus mit eigenem Mikrofon. Auf dem Main-Thread aufrufen.
    func startWithMicrophone(vocabulary: [String], onWords: @escaping ([String]) -> Void) throws {
        start(vocabulary: vocabulary, onWords: onWords)
#if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true)
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
#else
        let engine = AVAudioEngine()
        if let deviceUID, var id = Self.deviceID(uid: deviceUID), let unit = engine.inputNode.audioUnit {
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            // Nicht still auf das Standard-Mikrofon zurückfallen.
            guard status == noErr else { throw NSError(domain: "Sprechzettel", code: Int(status)) }
        } else if deviceUID != nil {
            throw NSError(domain: "Sprechzettel", code: 2)
        }
        let format = engine.inputNode.inputFormat(forBus: 0)
#endif
        guard format.channelCount > 0 else { throw NSError(domain: "Sprechzettel", code: 1) }
#if os(iOS)
        let tapFormat: AVAudioFormat? = format
#else
        let tapFormat: AVAudioFormat? = nil   // Gerätewechsel: das Format des Knotens nehmen
#endif
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: tapFormat) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.withLock { self.request?.append(buffer) }
        }
        engine.prepare()
        try engine.start()
        audioEngine = engine
    }

    /// Ton von der Kamera-Aufnahme. Wir wandeln ihn selbst in einen PCM-Puffer um,
    /// weil appendAudioSampleBuffer bei manchen Kamera-Formaten abstürzt.
    func append(_ sampleBuffer: CMSampleBuffer) {
        guard lock.withLock({ request != nil }) else { return }
        guard let buffer = Self.pcmBuffer(from: sampleBuffer) else {
            if !loggedConversionFailure { loggedConversionFailure = true; diag("speech: Ton konnte nicht umgewandelt werden") }
            return
        }
        lock.withLock { request?.append(buffer) }
    }

    static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer),
              let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              CMFormatDescriptionGetMediaType(description) == kCMMediaType_Audio,
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              streamDescription.pointee.mFormatID == kAudioFormatLinearPCM,
              let format = AVAudioFormat(streamDescription: streamDescription) else { return nil }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames),
                                                                  into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }

    func stop() {
        isActive = false
        restartTimer?.invalidate()
        restartTimer = nil
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
#if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
#endif
        }
        let (oldRequest, oldTask) = lock.withLock { () -> (SFSpeechAudioBufferRecognitionRequest?, SFSpeechRecognitionTask?) in
            defer { request = nil; task = nil }
            return (request, task)
        }
        oldRequest?.endAudio()
        oldTask?.cancel()
    }

#if os(macOS)
    private static func deviceID(uid: String) -> AudioDeviceID? {
        var adresse = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid = uid as CFString
        var id = AudioDeviceID(0)
        var groesse = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &adresse,
                                       UInt32(MemoryLayout<CFString>.size), $0, &groesse, &id)
        }
        return status == noErr && id != 0 ? id : nil
    }
#endif

    private func restartTask() {
        guard isActive else { return }
        let (oldRequest, oldTask) = lock.withLock { (request, task) }
        beginTask()
        oldRequest?.endAudio()
        oldTask?.finish()
    }

    private func beginTask() {
        guard let recognizer, recognizer.isAvailable else { return }
        let newRequest = SFSpeechAudioBufferRecognitionRequest()
        newRequest.shouldReportPartialResults = true
        newRequest.taskHint = .dictation
        newRequest.contextualStrings = vocabulary
        if recognizer.supportsOnDeviceRecognition { newRequest.requiresOnDeviceRecognition = true }
        diag("speech task locale=\(recognizer.locale.identifier) onDevice=\(newRequest.requiresOnDeviceRecognition)")
        lock.withLock { request = newRequest }

        // Nur Änderungen weitergeben. Nicht nach Wortzahl filtern: nach einer Sprechpause
        // beginnt die Erkennung einen neuen Abschnitt mit wenigen Wörtern.
        var lastSent: [String] = []
        let newTask = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
            guard let self else { return }
            let isCurrent = self.lock.withLock { self.request === newRequest }
            guard isCurrent else { return }
            if let result {
                let all = Normalizer.words(result.bestTranscription.formattedString)
                let words = Array(all.suffix(6))
                if !words.isEmpty, words != lastSent {
                    lastSent = words
                    let callback = self.onWords
                    DispatchQueue.main.async { callback?(words) }
                }
            }
            if let error { diag("speech error \(describe(error))") }
            if error != nil || result?.isFinal == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, self.isActive, self.lock.withLock({ self.request === newRequest }) else { return }
                    self.restartTask()
                }
            }
        }
        lock.withLock { task = newTask }
    }
}
