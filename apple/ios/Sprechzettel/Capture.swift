import AVFoundation
import SwiftUI
import UIKit

/// Kamera und Mikrofon. Schreibt das Video selbst (AVAssetWriter), damit derselbe Ton
/// gleichzeitig an die Spracherkennung gehen kann.
@Observable final class CaptureController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {

    var isRecording = false
    var level: Float = 0
    var cameraPosition: AVCaptureDevice.Position = .front
    var errorText: String?

    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored var onAudio: ((CMSampleBuffer) -> Void)?
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "capture.session")
    @ObservationIgnored private let dataQueue = DispatchQueue(label: "capture.data")
    @ObservationIgnored private let videoOutput = AVCaptureVideoDataOutput()
    @ObservationIgnored private let audioOutput = AVCaptureAudioDataOutput()
    @ObservationIgnored private var videoInput: AVCaptureDeviceInput?
    @ObservationIgnored private var configured = false
    @ObservationIgnored private var quality4K = false
    @ObservationIgnored private weak var previewLayer: AVCaptureVideoPreviewLayer?
    @ObservationIgnored private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var rotationObservations: [NSKeyValueObservation] = []

    // Nur auf dataQueue benutzt
    @ObservationIgnored private var writer: AVAssetWriter?
    @ObservationIgnored private var writerVideo: AVAssetWriterInput?
    @ObservationIgnored private var writerAudio: AVAssetWriterInput?
    @ObservationIgnored private var wantsRecording = false
    @ObservationIgnored private var sessionStarted = false
    @ObservationIgnored private var startTime = CMTime.invalid
    @ObservationIgnored private var lastTime = CMTime.invalid
    @ObservationIgnored private var outputURL: URL?
    @ObservationIgnored private var lastLevelUpdate = Date.distantPast
    @ObservationIgnored private var loggedAudioFormat = false
    @ObservationIgnored private var loggedMonoFailure = false
    @ObservationIgnored private var loggedVideoSkip = false

    static func requestAccess() async -> Bool {
        let video = await AVCaptureDevice.requestAccess(for: .video)
        let audio = await AVCaptureDevice.requestAccess(for: .audio)
        return video && audio
    }

    func attachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        layer.session = session
        previewLayer = layer
        updateRotation()
    }

    func start(quality4K: Bool) {
        self.quality4K = quality4K
        let position = cameraPosition
        sessionQueue.async {
            self.configure(position: position)
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.updateRotation() }
        }
    }

    func stop() {
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func switchCamera() {
        guard !isRecording else { return }
        cameraPosition = cameraPosition == .front ? .back : .front
        let position = cameraPosition
        sessionQueue.async {
            self.configure(position: position)
            DispatchQueue.main.async { self.updateRotation() }
        }
    }

    private func configure(position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if let videoInput { session.removeInput(videoInput) }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            DispatchQueue.main.async { self.errorText = "Kamera nicht verfügbar." }
            return
        }
        session.addInput(input)
        videoInput = input

        let preset: AVCaptureSession.Preset = quality4K ? .hd4K3840x2160 : .hd1920x1080
        session.sessionPreset = session.canSetSessionPreset(preset) ? preset : .high

        guard !configured else { return }
        if let mic = AVCaptureDevice.default(for: .audio), let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInput(micInput)
        }
        videoOutput.alwaysDiscardsLateVideoFrames = false
        videoOutput.setSampleBufferDelegate(self, queue: dataQueue)
        audioOutput.setSampleBufferDelegate(self, queue: dataQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
        configured = true
    }

    /// Hält Vorschau und Aufnahme aufrecht, egal wie das iPhone gehalten wird.
    private func updateRotation() {
        guard let device = videoInput?.device, let layer = previewLayer else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotationCoordinator = coordinator
        applyPreviewRotation(coordinator.videoRotationAngleForHorizonLevelPreview)
        applyCaptureRotation(coordinator.videoRotationAngleForHorizonLevelCapture)
        rotationObservations = [
            coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] c, _ in
                DispatchQueue.main.async { self?.applyPreviewRotation(c.videoRotationAngleForHorizonLevelPreview) }
            },
            coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] c, _ in
                DispatchQueue.main.async { self?.applyCaptureRotation(c.videoRotationAngleForHorizonLevelCapture) }
            },
        ]
    }

    private func applyPreviewRotation(_ angle: CGFloat) {
        if let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }

    private func applyCaptureRotation(_ angle: CGFloat) {
        guard !isRecording else { return }   // während der Aufnahme bleibt das Format fix
        sessionQueue.async {
            if let connection = self.videoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }

    // MARK: Aufnahme

    func startRecording() {
        errorText = nil
        diag("startRecording running=\(session.isRunning) interrupted=\(session.isInterrupted)")
        let url = Recording.directory.appendingPathComponent(UUID().uuidString + ".mov")
        isRecording = true
        dataQueue.async {
            self.outputURL = url
            self.loggedAudioFormat = false
            self.loggedVideoSkip = false
            self.writer = nil
            self.sessionStarted = false
            self.wantsRecording = true
        }
    }

    func stopRecording(completion: @escaping (URL?, Double) -> Void) {
        isRecording = false
        dataQueue.async {
            self.wantsRecording = false
            guard let writer = self.writer, self.sessionStarted else {
                diag("stop: writer=\(self.writer != nil) sessionStarted=\(self.sessionStarted) status=\(self.writer?.status.rawValue ?? -1) error=\(describe(self.writer?.error))")
                let reason = self.writer == nil ? "noch kein Bild von der Kamera" : "Schreiben nicht gestartet (\(self.writer?.error?.localizedDescription ?? "-"))"
                self.writer = nil
                DispatchQueue.main.async { self.errorText = "Grund: \(reason)"; completion(nil, 0) }
                return
            }
            let duration = CMTimeGetSeconds(CMTimeSubtract(self.lastTime, self.startTime))
            let url = self.outputURL
            self.writerVideo?.markAsFinished()
            self.writerAudio?.markAsFinished()
            writer.endSession(atSourceTime: self.lastTime)
            writer.finishWriting {
                diag("finish: status=\(writer.status.rawValue) error=\(describe(writer.error)) duration=\(duration)")
                DispatchQueue.main.async {
                    if writer.status != .completed { self.errorText = "Grund: \(writer.error?.localizedDescription ?? "Status \(writer.status.rawValue)")" }
                    completion(writer.status == .completed ? url : nil, duration)
                }
            }
            self.writer = nil
            self.writerVideo = nil
            self.writerAudio = nil
            self.sessionStarted = false
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            if wantsRecording, !loggedAudioFormat, let fd = CMSampleBufferGetFormatDescription(sampleBuffer),
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
                loggedAudioFormat = true
                diag("audio format id=\(asbd.mFormatID) rate=\(asbd.mSampleRate) ch=\(asbd.mChannelsPerFrame) bits=\(asbd.mBitsPerChannel) flags=\(asbd.mFormatFlags) mic=\(AVAudioSession.sharedInstance().currentRoute.inputs.map(\.portName))")
            }
            // Externe Mikrofone (z.B. DJI-Empfänger) liefern mehrere Kanäle: zuerst zu Mono mischen.
            guard let mono = MonoAudio.make(from: sampleBuffer) else {
                if !loggedMonoFailure { loggedMonoFailure = true; diag("mono: Format nicht unterstützt") }
                return
            }
            onAudio?(mono.buffer)
            updateLevel(mono.level)
            if sessionStarted, let input = writerAudio, input.isReadyForMoreMediaData,
               CMSampleBufferGetPresentationTimeStamp(mono.buffer) >= startTime {
                input.append(mono.buffer)
            }
            return
        }

        guard wantsRecording else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if writer == nil { setupWriter(for: sampleBuffer) }
        guard let writer, let input = writerVideo, writer.status == .writing else {
            if !loggedVideoSkip {
                loggedVideoSkip = true
                diag("video skip: writer=\(self.writer != nil) status=\(self.writer?.status.rawValue ?? -1) error=\(describe(self.writer?.error))")
            }
            return
        }
        if !sessionStarted {
            writer.startSession(atSourceTime: time)
            startTime = time
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData {
            input.append(sampleBuffer)
            lastTime = time
        }
    }

    private func setupWriter(for sampleBuffer: CMSampleBuffer) {
        guard let url = outputURL, let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let newWriter = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        let width = Int(dimensions.width), height = Int(dimensions.height)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(width, height) >= 3000 ? 40_000_000 : 12_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        // Feste Einstellungen statt Apples Empfehlung: funktionieren auch mit externen Mikrofonen (z.B. DJI).
        let audioSettings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1,
                                            AVSampleRateKey: AVAudioSession.sharedInstance().sampleRate,
                                            AVEncoderBitRateKey: 128_000]
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audio.expectsMediaDataInRealTime = true
        if newWriter.canAdd(video) { newWriter.add(video) }
        if newWriter.canAdd(audio) { newWriter.add(audio) }
        diag("setup: \(width)x\(height) audioSettings=\(audioSettings.count)")
        guard newWriter.startWriting() else {
            diag("startWriting failed: \(describe(newWriter.error))")
            DispatchQueue.main.async { self.errorText = "Aufnahme konnte nicht starten." }
            return
        }
        writer = newWriter
        writerVideo = video
        writerAudio = audio
    }

    private func updateLevel(_ decibels: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelUpdate) > 0.08 else { return }
        lastLevelUpdate = now
        let value = max(0, min(1, (decibels + 50) / 50))
        DispatchQueue.main.async { self.level = value }
    }
}

/// Mischt Ton mit beliebig vielen Kanälen (16-Bit oder Float, verschachtelt) zu Mono 16-Bit
/// und misst dabei den Pegel. Mono-Ton wird unverändert durchgereicht.
enum MonoAudio {
    static func make(from sampleBuffer: CMSampleBuffer) -> (buffer: CMSampleBuffer, level: Float)? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let channels = Int(asbd.mChannelsPerFrame)
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        guard channels >= 1, frames > 0, (isFloat && asbd.mBitsPerChannel == 32) || (!isFloat && asbd.mBitsPerChannel == 16)
        else { return nil }

        var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: &bytes) == noErr else { return nil }

        // Kanal 1 und 2 zusammenzählen (DJI: Sender 1 und 2), weitere Kanäle ignorieren.
        let used = min(channels, 2)
        var mono = [Int16](repeating: 0, count: frames)
        var sumSquares: Double = 0
        bytes.withUnsafeBytes { raw in
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<used {
                    let index = frame * channels + channel
                    if isFloat {
                        sum += raw.load(fromByteOffset: index * 4, as: Float.self)
                    } else {
                        sum += Float(raw.load(fromByteOffset: index * 2, as: Int16.self)) / 32768
                    }
                }
                let clamped = max(-1, min(1, sum))
                mono[frame] = Int16(clamped * 32767)
                sumSquares += Double(clamped * clamped)
            }
        }
        let rms = sqrt(sumSquares / Double(frames))
        let level = Float(20 * log10(max(rms, 1e-8)))
        if channels == 1, !isFloat { return (sampleBuffer, level) }

        var monoDescription = AudioStreamBasicDescription(
            mSampleRate: asbd.mSampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &monoDescription, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &format) == noErr, let format else { return nil }
        var monoBlock: CMBlockBuffer?
        let length = frames * 2
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: length,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &monoBlock) == noErr,
              let monoBlock,
              mono.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: monoBlock,
                                                                   offsetIntoDestination: 0, dataLength: length) }) == noErr
        else { return nil }
        var result: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: monoBlock, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            packetDescriptions: nil, sampleBufferOut: &result) == noErr, let result else { return nil }
        return (result, level)
    }
}

/// Schreibt Diagnosezeilen nach Documents/diag.log (abholbar per devicectl).
func diag(_ text: String) {
    print("DIAG " + text)
    let url = URL.documentsDirectory.appending(path: "diag.log")
    let line = "\(Date().formatted(.iso8601)) \(text)\n"
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
    } else {
        try? Data(line.utf8).write(to: url)
    }
}

func describe(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "nil" }
    var text = "\(error.domain) \(error.code) \(error.localizedDescription)"
    if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
        text += " | underlying \(underlying.domain) \(underlying.code)"
    }
    return text
}

struct CameraPreview: UIViewRepresentable {
    let controller: CaptureController

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.videoGravity = .resizeAspectFill
        controller.attachPreview(view.previewLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

struct LevelMeter: View {
    var level: Float

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<16, id: \.self) { index in
                Capsule()
                    .fill(Float(index) / 16 < level ? Color.green : Color.gray.opacity(0.4))
                    .frame(width: 5, height: 14)
            }
            Text("Mikrofon").font(.caption).foregroundStyle(.secondary).padding(.leading, 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mikrofonpegel")
    }
}
