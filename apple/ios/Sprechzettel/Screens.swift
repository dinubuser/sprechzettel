import SwiftUI
import SwiftData
import AVKit
import Photos

// MARK: - Skripte

struct ScriptsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Folder.name) private var folders: [Folder]
    @Query(sort: \Script.updatedAt, order: .reverse) private var scripts: [Script]
    @State private var search = ""
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var openScript: Script?

    private var searchResults: [Script] {
        scripts.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.body.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !search.isEmpty {
                    ForEach(searchResults) { ScriptRow(script: $0, folders: folders) }
                } else {
                    if !folders.isEmpty {
                        Section("Ordner") {
                            ForEach(folders) { folder in
                                NavigationLink(value: folder) {
                                    LabeledContent {
                                        Text("\(folder.scripts.count)")
                                    } label: {
                                        Label(folder.name, systemImage: "folder")
                                    }
                                }
                            }
                            .onDelete { offsets in offsets.forEach { context.delete(folders[$0]) } }
                        }
                    }
                    Section("Skripte") {
                        ForEach(scripts.filter { $0.folder == nil }) { ScriptRow(script: $0, folders: folders) }
                    }
                }
            }
            .navigationTitle("Skripte")
            .searchable(text: $search, prompt: "Suchen")
            .toolbar {
                Menu {
                    Button("Neues Skript", systemImage: "doc.badge.plus") { newScript() }
                    Button("Neuer Ordner", systemImage: "folder.badge.plus") { showNewFolder = true }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Neu")
            }
            .alert("Neuer Ordner", isPresented: $showNewFolder) {
                TextField("Name", text: $newFolderName)
                Button("Anlegen") {
                    let name = newFolderName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { context.insert(Folder(name: name)) }
                    newFolderName = ""
                }
                Button("Abbrechen", role: .cancel) { newFolderName = "" }
            }
            .navigationDestination(for: Script.self) { ScriptEditorView(script: $0) }
            .navigationDestination(for: Folder.self) { FolderView(folder: $0) }
            .navigationDestination(item: $openScript) { ScriptEditorView(script: $0) }
            .task { seedIfNeeded() }
        }
    }

    private func newScript() {
        let script = Script()
        context.insert(script)
        openScript = script
    }

    private func seedIfNeeded() {
        let key = "seeded"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard scripts.isEmpty else { return }
        context.insert(Script(title: "Willkommen", body: """
        Hallo! Das ist dein eigener Teleprompter.

        Tippe unten auf Aufnehmen. Im Modus Stimme folgen läuft der Text mit, sobald du sprichst. Machst du eine Pause, wartet er auf dich.

        Im Modus Feste Geschwindigkeit stellst du das Tempo mit dem Regler ein. Ein Tippen auf den Text hält ihn an.
        """))
    }
}

struct ScriptRow: View {
    @Environment(\.modelContext) private var context
    let script: Script
    let folders: [Folder]
    @State private var showRecord = false

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: script) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(script.title).font(.headline)
                    Text(script.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Button { showRecord = true } label: {
                Image(systemName: "video.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Color.red, in: Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(script.title) aufnehmen")
        }
        .fullScreenCover(isPresented: $showRecord) { RecordView(script: script) }
        .swipeActions {
            Button(role: .destructive) { context.delete(script) } label: { Label("Löschen", systemImage: "trash") }
        }
        .contextMenu {
            Menu("Verschieben nach", systemImage: "folder") {
                Button("Kein Ordner") { script.folder = nil }
                ForEach(folders) { folder in Button(folder.name) { script.folder = folder } }
            }
            Button("Löschen", systemImage: "trash", role: .destructive) { context.delete(script) }
        }
    }
}

struct FolderView: View {
    @Environment(\.modelContext) private var context
    @Bindable var folder: Folder
    @Query(sort: \Folder.name) private var folders: [Folder]
    @State private var openScript: Script?
    @State private var showRename = false
    @State private var newName = ""

    var body: some View {
        List {
            ForEach(folder.scripts.sorted { $0.updatedAt > $1.updatedAt }) { ScriptRow(script: $0, folders: folders) }
        }
        .overlay {
            if folder.scripts.isEmpty {
                ContentUnavailableView("Leerer Ordner", systemImage: "folder", description: Text("Tippe auf Plus für ein neues Skript."))
            }
        }
        .navigationTitle(folder.name)
        .toolbar {
            Button("Umbenennen", systemImage: "pencil") { newName = folder.name; showRename = true }
            Button("Neues Skript", systemImage: "plus") {
                let script = Script(folder: folder)
                context.insert(script)
                openScript = script
            }
        }
        .alert("Ordner umbenennen", isPresented: $showRename) {
            TextField("Name", text: $newName)
            Button("Sichern") { if !newName.isEmpty { folder.name = newName } }
            Button("Abbrechen", role: .cancel) {}
        }
        .navigationDestination(item: $openScript) { ScriptEditorView(script: $0) }
    }
}

struct ScriptEditorView: View {
    @Bindable var script: Script
    var showsLaunchButtons = true
    @Environment(\.dismiss) private var dismiss
    @State private var showRecord = false
    @State private var showRead = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Titel", text: $script.title)
                .font(.title2.bold())
                .padding(.horizontal)
            TextEditor(text: $script.body)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
        }
        .onChange(of: script.body) { script.updatedAt = .now }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsLaunchButtons {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showRead = true } label: { Label("Lesen", systemImage: "text.alignleft") }
                    Button { showRecord = true } label: { Label("Aufnehmen", systemImage: "video.fill") }
                }
            } else {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .fullScreenCover(isPresented: $showRecord) { RecordView(script: script) }
        .fullScreenCover(isPresented: $showRead) { ReadView(script: script) }
    }
}

// MARK: - Aufnahmen

struct RecordingsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @State private var selected: Recording?
    @State private var isSelecting = false
    @State private var marked = Set<PersistentIdentifier>()
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 18) {
                    ForEach(recordings) { recording in
                        Button {
                            if isSelecting { toggleMark(recording) } else { selected = recording }
                        } label: {
                            RecordingCell(recording: recording)
                                .overlay(alignment: .topTrailing) {
                                    if isSelecting {
                                        Image(systemName: marked.contains(recording.persistentModelID) ? "checkmark.circle.fill" : "circle")
                                            .font(.title)
                                            .foregroundStyle(.white, .orange)
                                            .padding(8)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Löschen", systemImage: "trash", role: .destructive) { delete([recording]) }
                        }
                    }
                }
                .padding()
            }
            .toolbar {
                if !recordings.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(isSelecting ? "Fertig" : "Auswählen") {
                            isSelecting.toggle()
                            marked.removeAll()
                        }
                    }
                }
                if isSelecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Löschen (\(marked.count))", role: .destructive) { confirmDelete = true }
                            .disabled(marked.isEmpty)
                    }
                }
            }
            .confirmationDialog("\(marked.count) Aufnahmen löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    delete(recordings.filter { marked.contains($0.persistentModelID) })
                    marked.removeAll()
                    isSelecting = false
                }
            }
            .overlay {
                if recordings.isEmpty {
                    ContentUnavailableView("Noch keine Aufnahmen", systemImage: "video",
                                           description: Text("Öffne ein Skript und tippe auf Aufnehmen."))
                }
            }
            .navigationTitle("Aufnahmen")
            .sheet(item: $selected) { RecordingDetail(recording: $0) }
        }
    }

    private func toggleMark(_ recording: Recording) {
        let id = recording.persistentModelID
        if marked.contains(id) { marked.remove(id) } else { marked.insert(id) }
    }

    private func delete(_ items: [Recording]) {
        for recording in items {
            try? FileManager.default.removeItem(at: recording.url)
            context.delete(recording)
        }
    }
}

struct RecordingCell: View {
    let recording: Recording
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.gray.opacity(0.2))
                .frame(height: 220)
                .overlay {
                    if let thumbnail { Image(uiImage: thumbnail).resizable().scaledToFill() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .bottomTrailing) {
                    Text(formatDuration(recording.duration))
                        .font(.caption.bold()).monospacedDigit()
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(8)
                }
            Text(recording.title).font(.subheadline.bold()).lineLimit(2)
            Text(recording.createdAt.formatted(date: .numeric, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }
        .task {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 400, height: 400)
            if let (image, _) = try? await generator.image(at: .zero) { thumbnail = UIImage(cgImage: image) }
        }
    }
}

struct RecordingDetail: View {
    let recording: Recording
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var player: AVPlayer?
    @State private var message: String?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VideoPlayer(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                HStack(spacing: 12) {
                    Button { Task { await saveToPhotos() } } label: {
                        Label("In Fotos sichern", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    ShareLink(item: recording.url) { Label("Teilen", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered)
                    Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Löschen")
                }
            }
            .padding()
            .navigationTitle(recording.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .confirmationDialog("Aufnahme löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    player?.pause()
                    try? FileManager.default.removeItem(at: recording.url)
                    context.delete(recording)
                    dismiss()
                }
            }
            .onAppear {
                player = AVPlayer(url: recording.url)
                player?.play()
            }
            .onDisappear { player?.pause() }
        }
    }

    private func saveToPhotos() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = "Kein Zugriff auf Fotos. Bitte in den iPhone-Einstellungen erlauben."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: recording.url)
            }
            message = "In Fotos gesichert."
        } catch {
            message = "Sichern fehlgeschlagen."
        }
    }
}

// MARK: - Timer

struct TimerView: View {
    @AppStorage(Pref.timerSeconds) private var target = 60
    @State private var endDate: Date?
    @State private var pausedRemaining: Double?
    @State private var showPicker = false

    var body: some View {
        NavigationStack {
            VStack {
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    let remaining = remaining(at: context.date)
                    ZStack {
                        Circle().stroke(Color.gray.opacity(0.3), lineWidth: 24)
                        Circle()
                            .trim(from: 0, to: target > 0 ? remaining / Double(target) : 0)
                            .stroke(remaining <= 10 && endDate != nil ? Color.red : Color.orange,
                                    style: StrokeStyle(lineWidth: 24, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.1), value: remaining)
                        Text(formatDuration(remaining))
                            .font(.system(size: 64, weight: .semibold, design: .monospaced))
                    }
                    .padding(40)
                }
                Spacer()
                HStack {
                    Button { endDate = nil; pausedRemaining = nil } label: { Image(systemName: "stop.fill") }
                        .accessibilityLabel("Stopp")
                    Spacer()
                    Button("Zielzeit auswählen") { showPicker = true }
                    Spacer()
                    Button { toggle() } label: { Image(systemName: endDate == nil ? "play.fill" : "pause.fill") }
                        .accessibilityLabel(endDate == nil ? "Start" : "Pause")
                }
                .font(.title2)
                .padding(32)
            }
            .navigationTitle("Visueller Timer")
            .sheet(isPresented: $showPicker) { TargetPicker(seconds: $target).presentationDetents([.height(320)]) }
        }
    }

    private func remaining(at date: Date) -> Double {
        if let endDate { return max(0, endDate.timeIntervalSince(date)) }
        return pausedRemaining ?? Double(target)
    }

    private func toggle() {
        if let endDate {
            pausedRemaining = max(0, endDate.timeIntervalSinceNow)
            self.endDate = nil
        } else {
            let start = pausedRemaining ?? Double(target)
            endDate = .now.addingTimeInterval(start > 0 ? start : Double(target))
            pausedRemaining = nil
        }
    }
}

struct TargetPicker: View {
    @Binding var seconds: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HStack {
                Picker("Minuten", selection: Binding(get: { seconds / 60 }, set: { seconds = $0 * 60 + seconds % 60 })) {
                    ForEach(0..<60, id: \.self) { Text("\($0) min").tag($0) }
                }
                Picker("Sekunden", selection: Binding(get: { seconds % 60 }, set: { seconds = seconds / 60 * 60 + $0 })) {
                    ForEach(0..<60, id: \.self) { Text("\($0) s").tag($0) }
                }
            }
            .pickerStyle(.wheel)
            .navigationTitle("Zielzeit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}

// MARK: - Einstellungen

struct SettingsView: View {
    @AppStorage(Pref.fontSize) private var fontSize = Pref.fontSizeDefault
    @AppStorage(Pref.lineSpacing) private var lineSpacing = Pref.lineSpacingDefault
    @AppStorage(Pref.textColor) private var textColor = TextColorChoice.weiss
    @AppStorage(Pref.mirrored) private var mirrored = false
    @AppStorage(Pref.countdown) private var countdown = Pref.countdownDefault
    @AppStorage(Pref.quality4K) private var quality4K = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    LabeledContent("Schriftgrösse \(Int(fontSize))") {
                        Slider(value: $fontSize, in: 20...80, step: 1)
                    }
                    LabeledContent("Zeilenabstand \(Int(lineSpacing))") {
                        Slider(value: $lineSpacing, in: 0...30, step: 1)
                    }
                    Picker("Textfarbe", selection: $textColor) {
                        ForEach(TextColorChoice.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Spiegeln (für Teleprompter-Glas)", isOn: $mirrored)
                    Text("So sieht dein Text aus.")
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(textColor.color)
                        .lineSpacing(lineSpacing)
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowBackground(Color.black)
                }
                Section {
                    Picker("Countdown vor der Aufnahme", selection: $countdown) {
                        Text("Aus").tag(0)
                        Text("3 s").tag(3)
                        Text("5 s").tag(5)
                    }
                    Picker("Qualität", selection: $quality4K) {
                        Text("1080p").tag(false)
                        Text("4K").tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Aufnahme")
                } footer: {
                    Text("Hochformat oder Querformat: Halte das iPhone einfach so, wie du filmen willst. Die Qualität gilt ab der nächsten Aufnahme.")
                }
                Section {
                    Button("Textfeld auf Standard zurücksetzen") { Pref.resetBox() }
                }
            }
            .navigationTitle("Einstellungen")
        }
    }
}
