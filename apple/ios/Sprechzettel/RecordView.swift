import SwiftUI
import SwiftData
import UIKit

/// Kamera im Vollbild mit verschiebbarem Textfeld.
struct RecordView: View {
    @Bindable var script: Script
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @AppStorage(Pref.fontSize) private var fontSize = Pref.fontSizeDefault
    @AppStorage(Pref.lineSpacing) private var lineSpacing = Pref.lineSpacingDefault
    @AppStorage(Pref.textColor) private var textColor = TextColorChoice.weiss
    @AppStorage(Pref.mirrored) private var mirrored = false
    @AppStorage(Pref.countdown) private var countdown = Pref.countdownDefault
    @AppStorage(Pref.quality4K) private var quality4K = false
    @AppStorage(Pref.speed) private var speed = Pref.speedDefault
    @AppStorage(Pref.mode) private var mode = PrompterMode.voice
    @AppStorage(Pref.boxX) private var boxX = Pref.boxXDefault
    @AppStorage(Pref.boxY) private var boxY = Pref.boxYDefault
    @AppStorage(Pref.boxW) private var boxW = Pref.boxWDefault
    @AppStorage(Pref.boxH) private var boxH = Pref.boxHDefault

    @State private var capture = CaptureController()
    @State private var engine: PrompterEngine
    @State private var speech = SpeechFollower()
    @State private var countdownValue: Int?
    @State private var recordStart: Date?
    @State private var showEditor = false
    @State private var showSettings = false
    @State private var message: String?
    @State private var accessDenied = false
    @State private var moveStart: CGPoint?
    @State private var resizeStart: CGSize?

    init(script: Script) {
        self.script = script
        _engine = State(initialValue: PrompterEngine(text: script.body))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                CameraPreview(controller: capture).ignoresSafeArea()
                promptBox(in: geo.size)
                VStack {
                    topBar
                    Spacer()
                    bottomPanel
                }
                .padding(.horizontal)
                if let countdownValue {
                    Text("\(countdownValue)")
                        .font(.system(size: 140, weight: .bold, design: .rounded))
                        .shadow(radius: 12)
                }
                if let message {
                    Text(message).padding().background(.ultraThinMaterial, in: Capsule())
                }
                if accessDenied { deniedView }
            }
        }
        .statusBarHidden()
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            guard await CaptureController.requestAccess() else { accessDenied = true; return }
            capture.onAudio = { [speech] buffer in speech.append(buffer) }
            capture.start(quality4K: quality4K)
            _ = await SpeechFollower.requestAuthorization()
        }
        .onDisappear {
            if capture.isRecording { finishRecording() }
            pausePrompter()
            capture.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: script.body) { engine.load(script.body) }
        .onChange(of: mode) {
            guard engine.isRunning else { return }
            if mode == .voice { startSpeech() } else { speech.stop() }
        }
        .sheet(isPresented: $showEditor) {
            NavigationStack { ScriptEditorView(script: script, showsLaunchButtons: false) }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
    }

    // MARK: Teile

    private func promptBox(in size: CGSize) -> some View {
        let rect = CGRect(x: boxX * size.width, y: boxY * size.height, width: boxW * size.width, height: boxH * size.height)
        return PrompterView(engine: engine, mode: mode, fontSize: fontSize, lineSpacing: lineSpacing,
                            color: textColor.color, mirrored: mirrored, speedPercent: speed) { togglePrompter() }
            .frame(width: rect.width, height: rect.height)
            .background(.black.opacity(0.45))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(alignment: .bottomLeading) {
                handle("arrow.up.and.down.and.arrow.left.and.right")
                    .gesture(DragGesture().onChanged { value in
                        let start = moveStart ?? CGPoint(x: boxX, y: boxY)
                        moveStart = start
                        boxX = min(max(0, start.x + value.translation.width / size.width), 1 - boxW)
                        boxY = min(max(0, start.y + value.translation.height / size.height), 1 - boxH)
                    }.onEnded { _ in moveStart = nil })
                    .accessibilityLabel("Textfeld verschieben")
            }
            .overlay(alignment: .bottomTrailing) {
                handle("arrow.up.left.and.arrow.down.right")
                    .gesture(DragGesture().onChanged { value in
                        let start = resizeStart ?? CGSize(width: boxW, height: boxH)
                        resizeStart = start
                        boxW = min(max(0.3, start.width + value.translation.width / size.width), 1 - boxX)
                        boxH = min(max(0.15, start.height + value.translation.height / size.height), 1 - boxY)
                    }.onEnded { _ in resizeStart = nil })
                    .accessibilityLabel("Textfeld vergrössern oder verkleinern")
            }
            .position(x: rect.midX, y: rect.midY)
    }

    private func handle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(.orange)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    private var topBar: some View {
        HStack {
            roundButton("xmark", label: "Schliessen") { dismiss() }
            Spacer()
            if let recordStart {
                TimelineView(.periodic(from: recordStart, by: 1)) { context in
                    Text(formatDuration(context.date.timeIntervalSince(recordStart)))
                        .monospacedDigit().bold()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.red, in: Capsule())
                }
            }
            Spacer()
            roundButton("arrow.triangle.2.circlepath.camera", label: "Kamera wechseln") { capture.switchCamera() }
                .disabled(capture.isRecording)
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            PrompterControls(engine: engine, mode: $mode, speed: $speed) { togglePrompter() }
            HStack {
                roundButton("square.and.pencil", label: "Text bearbeiten") { showEditor = true }
                    .disabled(capture.isRecording)
                Spacer()
                Button { Task { await recordTapped() } } label: {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                        if capture.isRecording {
                            RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                        } else {
                            Circle().fill(.red).frame(width: 62, height: 62)
                        }
                    }
                }
                .accessibilityLabel(capture.isRecording ? "Aufnahme beenden" : "Aufnahme starten")
                .disabled(countdownValue != nil)
                Spacer()
                roundButton("gearshape", label: "Einstellungen") { showSettings = true }
                    .disabled(capture.isRecording)
            }
            LevelMeter(level: capture.level)
            if let error = capture.errorText { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        .padding(.bottom, 8)
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 50, height: 50)
                .background(.black.opacity(0.5), in: Circle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }

    private var deniedView: some View {
        VStack(spacing: 12) {
            Text("Kamera oder Mikrofon nicht erlaubt").font(.headline)
            Text("Erlaube den Zugriff in den iPhone-Einstellungen unter Sprechzettel.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Einstellungen öffnen") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding()
    }

    // MARK: Abläufe

    private func togglePrompter() {
        engine.isRunning ? pausePrompter() : startPrompter()
    }

    private func startPrompter() {
        engine.isRunning = true
        if mode == .voice { startSpeech() }
    }

    private func pausePrompter() {
        engine.isRunning = false
        speech.stop()
    }

    private func startSpeech() {
        speech.start(vocabulary: engine.vocabulary) { [engine] words in engine.heard(words) }
    }

    private func recordTapped() async {
        if capture.isRecording { finishRecording(); return }
        if countdown > 0 {
            for value in stride(from: countdown, to: 0, by: -1) {
                countdownValue = value
                try? await Task.sleep(for: .seconds(1))
            }
            countdownValue = nil
        }
        capture.startRecording()
        recordStart = .now
        startPrompter()
    }

    private func finishRecording() {
        pausePrompter()
        recordStart = nil
        let title = script.title
        capture.stopRecording { url, duration in
            guard let url else { show("Aufnahme fehlgeschlagen"); return }
            context.insert(Recording(title: title, fileName: url.lastPathComponent, duration: duration))
            show("Gespeichert unter Aufnahmen")
        }
    }

    private func show(_ text: String) {
        message = text
        Task {
            try? await Task.sleep(for: .seconds(2))
            message = nil
        }
    }
}

/// Text im Vollbild ohne Kamera, zum Üben.
struct ReadView: View {
    let script: Script
    @Environment(\.dismiss) private var dismiss

    @AppStorage(Pref.fontSize) private var fontSize = Pref.fontSizeDefault
    @AppStorage(Pref.lineSpacing) private var lineSpacing = Pref.lineSpacingDefault
    @AppStorage(Pref.textColor) private var textColor = TextColorChoice.weiss
    @AppStorage(Pref.mirrored) private var mirrored = false
    @AppStorage(Pref.speed) private var speed = Pref.speedDefault
    @AppStorage(Pref.mode) private var mode = PrompterMode.voice

    @State private var engine: PrompterEngine
    @State private var speech = SpeechFollower()
    @State private var errorText: String?

    init(script: Script) {
        self.script = script
        _engine = State(initialValue: PrompterEngine(text: script.body))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            PrompterView(engine: engine, mode: mode, fontSize: fontSize, lineSpacing: lineSpacing,
                         color: textColor.color, mirrored: mirrored, speedPercent: speed) { toggle() }
                .padding(.top, 56)
            VStack(spacing: 8) {
                if let errorText { Text(errorText).font(.footnote).foregroundStyle(.red) }
                PrompterControls(engine: engine, mode: $mode, speed: $speed) { toggle() }
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .padding()
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.title3).frame(width: 50, height: 50)
                    .background(.white.opacity(0.15), in: Circle())
            }
            .foregroundStyle(.white)
            .accessibilityLabel("Schliessen")
            .padding()
        }
        .statusBarHidden()
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: mode) { if engine.isRunning { stop(); start() } }
    }

    private func toggle() { engine.isRunning ? stop() : start() }

    private func start() {
        errorText = nil
        engine.isRunning = true
        guard mode == .voice else { return }
        Task {
            guard await SpeechFollower.requestAuthorization() else {
                errorText = "Spracherkennung nicht erlaubt. Bitte in den iPhone-Einstellungen freigeben."
                engine.isRunning = false
                return
            }
            do {
                try speech.startWithMicrophone(vocabulary: engine.vocabulary) { [engine] words in engine.heard(words) }
            } catch {
                errorText = "Mikrofon konnte nicht starten."
                engine.isRunning = false
            }
        }
    }

    private func stop() {
        engine.isRunning = false
        speech.stop()
    }
}
