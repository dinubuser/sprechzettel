import SwiftUI
import SwiftData

@main
struct SprechzettelApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
        .modelContainer(for: [Folder.self, Script.self, Recording.self])
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            Tab("Skripte", systemImage: "doc.text") { ScriptsView() }
            Tab("Aufnahmen", systemImage: "video") { RecordingsView() }
            Tab("Timer", systemImage: "timer") { TimerView() }
            Tab("Einstellungen", systemImage: "gearshape") { SettingsView() }
        }
    }
}

// MARK: - Daten

@Model final class Folder {
    var name: String
    var createdAt: Date
    @Relationship(deleteRule: .nullify, inverse: \Script.folder) var scripts: [Script] = []

    init(name: String) {
        self.name = name
        self.createdAt = .now
    }
}

@Model final class Script {
    var title: String
    var body: String
    var createdAt: Date
    var updatedAt: Date
    var folder: Folder?

    init(title: String = "Neues Skript", body: String = "", folder: Folder? = nil) {
        self.title = title
        self.body = body
        self.createdAt = .now
        self.updatedAt = .now
        self.folder = folder
    }
}

@Model final class Recording {
    var title: String
    var fileName: String
    var duration: Double
    var createdAt: Date

    init(title: String, fileName: String, duration: Double) {
        self.title = title
        self.fileName = fileName
        self.duration = duration
        self.createdAt = .now
    }

    var url: URL { Recording.directory.appendingPathComponent(fileName) }

    static var directory: URL {
        let dir = URL.documentsDirectory.appending(path: "Aufnahmen")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

// MARK: - Einstellungen

enum Pref {
    static let fontSize = "fontSize", fontSizeDefault = 34.0
    static let lineSpacing = "lineSpacing", lineSpacingDefault = 8.0
    static let textColor = "textColor"
    static let mirrored = "mirrored"
    static let countdown = "countdown", countdownDefault = 3
    static let quality4K = "quality4K"
    static let speed = "speed", speedDefault = 80.0
    static let mode = "mode"
    static let boxX = "boxX", boxXDefault = 0.03
    static let boxY = "boxY", boxYDefault = 0.02
    static let boxW = "boxW", boxWDefault = 0.94
    static let boxH = "boxH", boxHDefault = 0.36
    static let timerSeconds = "timerSeconds"

    static func resetBox() {
        for key in [boxX, boxY, boxW, boxH] { UserDefaults.standard.removeObject(forKey: key) }
    }
}

enum TextColorChoice: String, CaseIterable, Identifiable {
    case weiss, gelb, gruen
    var id: String { rawValue }
    var label: String { ["weiss": "Weiss", "gelb": "Gelb", "gruen": "Grün"][rawValue]! }
    var color: Color {
        switch self {
        case .weiss: .white
        case .gelb: .yellow
        case .gruen: .green
        }
    }
}

func formatDuration(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded(.up)))
    return String(format: "%d:%02d", s / 60, s % 60)
}
