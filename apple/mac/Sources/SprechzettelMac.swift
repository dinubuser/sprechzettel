import SwiftUI
import AppKit
import AVFoundation
import Carbon.HIToolbox
import PrompterCore

func diag(_ text: String) { print("DIAG " + text) }

func describe(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "nil" }
    return "\(error.domain) \(error.code) \(error.localizedDescription)"
}

@Observable final class Modell {
    let engine: PrompterEngine
    private let follower = SpeechFollower()
    var meldung = ""

    var skript: String { didSet { UserDefaults.standard.set(skript, forKey: "skript"); stop(); engine.load(skript); engine.reset() } }
    var mode: PrompterMode { didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode"); stop() } }
    var speed: Double { didSet { UserDefaults.standard.set(speed, forKey: "speed") } }
    var schrift: Double { didSet { UserDefaults.standard.set(schrift, forKey: "schrift") } }
    var mikrofon: String { didSet { UserDefaults.standard.set(mikrofon, forKey: "mikrofon"); stop() } }

    init() {
        let d = UserDefaults.standard
        let text = d.string(forKey: "skript") ?? "Hier steht dein Text. Klicke unten auf «Skript», füge ihn ein und starte mit Control, Option und P."
        skript = text
        engine = PrompterEngine(text: text)
        mode = PrompterMode(rawValue: d.string(forKey: "mode") ?? "") ?? .voice
        speed = d.object(forKey: "speed") as? Double ?? 100
        schrift = d.object(forKey: "schrift") as? Double ?? 30
        mikrofon = d.string(forKey: "mikrofon") ?? ""
    }

    var mikrofone: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    func umschalten() { engine.isRunning ? stop() : start() }

    func stop() {
        follower.stop()
        engine.isRunning = false
    }

    private func start() {
        meldung = ""
        guard mode == .voice else { engine.isRunning = true; return }
        Task { @MainActor in
            guard await AVCaptureDevice.requestAccess(for: .audio), await SpeechFollower.requestAuthorization() else {
                meldung = "Mikrofon oder Spracherkennung nicht erlaubt (Systemeinstellungen › Datenschutz)."
                return
            }
            do {
                follower.deviceUID = mikrofon.isEmpty ? nil : mikrofon
                try follower.startWithMicrophone(vocabulary: engine.vocabulary) { [weak self] words in self?.engine.heard(words) }
                engine.isRunning = true
            } catch {
                follower.stop()
                meldung = "Mikrofon lässt sich nicht starten."
                diag(describe(error))
            }
        }
    }
}

struct LeseAnsicht: View {
    @Bindable var modell: Modell
    var skriptOeffnen: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            PrompterView(engine: modell.engine, mode: modell.mode, fontSize: modell.schrift, lineSpacing: 6,
                         color: .white, mirrored: false, speedPercent: modell.speed, onTap: modell.umschalten)
                .frame(minHeight: 90)
            if !modell.meldung.isEmpty { Text(modell.meldung).font(.footnote).foregroundStyle(.orange) }
            PrompterControls(engine: modell.engine, mode: $modell.mode, speed: $modell.speed, onToggle: modell.umschalten)
            HStack {
                Button("Skript", action: skriptOeffnen)
                Picker("Mikrofon", selection: $modell.mikrofon) {
                    Text("Standard").tag("")
                    ForEach(modell.mikrofone, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }
                .frame(maxWidth: 260)
                Spacer()
                Image(systemName: "textformat.size")
                Slider(value: $modell.schrift, in: 18...56).frame(width: 110)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }
}

struct SkriptAnsicht: View {
    @Bindable var modell: Modell
    @State private var entwurf = ""

    var body: some View {
        VStack(alignment: .trailing) {
            TextEditor(text: $entwurf).font(.system(size: 15))
            HStack {
                Button("Datei öffnen …") {
                    let auswahl = NSOpenPanel()
                    auswahl.sharingType = .none
                    auswahl.allowedContentTypes = [.plainText, .text]
                    if auswahl.runModal() == .OK, let url = auswahl.url, let text = try? String(contentsOf: url, encoding: .utf8) {
                        entwurf = text
                    }
                }
                Spacer()
                Button("Übernehmen") { modell.skript = entwurf; NSApp.keyWindow?.close() }
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(12)
        .onAppear { entwurf = modell.skript }
    }
}

/// Tastenkürzel, die auch gelten, wenn Zoom vorne ist. Braucht kein Bedienungshilfen-Recht.
enum Kuerzel {
    private static var aktionen: [UInt32: () -> Void] = [:]

    static func registrieren(_ liste: [(Int, () -> Void)]) {
        var art = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            Kuerzel.aktionen[id.id]?()
            return noErr
        }, 1, &art, nil, nil)
        for (index, (taste, aktion)) in liste.enumerated() {
            let id = UInt32(index + 1)
            aktionen[id] = aktion
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(taste), UInt32(controlKey | optionKey),
                                             EventHotKeyID(signature: 0x5350_5A54, id: id), GetApplicationEventTarget(), 0, &ref)
            if status != noErr { diag("Tastenkürzel \(id) belegt: \(status)") }
        }
    }
}

final class Delegierter: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let modell = Modell()
    private var leser: NSPanel!
    private var editor: NSWindow?
    private var menueSymbol: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let schirm = NSScreen.main!.visibleFrame
        let groesse = NSSize(width: 640, height: 260)
        leser = NSPanel(contentRect: NSRect(x: schirm.midX - groesse.width / 2, y: schirm.maxY - groesse.height - 28,
                                            width: groesse.width, height: groesse.height),
                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        leser.title = "Sprechzettel"
        leser.level = .floating
        leser.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        leser.hidesOnDeactivate = false
        leser.isReleasedWhenClosed = false
        leser.sharingType = .none   // Zoom filmt das Fenster nicht mit (getestet 2026-12-14)
        leser.contentMinSize = NSSize(width: 520, height: 220)
        leser.contentView = NSHostingView(rootView: LeseAnsicht(modell: modell) { [weak self] in self?.skriptOeffnen() })
        leser.delegate = self
        leser.orderFrontRegardless()

        // Gelber Knopf: ganz ausblenden. Ohne Dock-Symbol gäbe es sonst keinen Weg zurück,
        // darum holen Menüleisten-Symbol, ⌃⌥H oder ein Doppelklick auf die App das Fenster wieder.
        let gelb = leser.standardWindowButton(.miniaturizeButton)
        gelb?.isEnabled = true
        gelb?.target = self
        gelb?.action = #selector(umblenden)
        menueSymbol = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menueSymbol.button?.image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "Sprechzettel")
        let menue = NSMenu()
        menue.addItem(withTitle: "Sprechzettel ein- oder ausblenden", action: #selector(umblenden), keyEquivalent: "").target = self
        menue.addItem(withTitle: "Beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menueSymbol.menu = menue

        Kuerzel.registrieren([
            (kVK_ANSI_P, { [modell] in modell.umschalten() }),
            (kVK_ANSI_R, { [modell] in modell.engine.reset() }),
            (kVK_UpArrow, { [modell] in modell.speed = min(200, modell.speed + 10) }),
            (kVK_DownArrow, { [modell] in modell.speed = max(40, modell.speed - 10) }),
            (kVK_ANSI_H, { [weak self] in self?.umblenden() }),
        ])
    }

    @objc private func umblenden() {
        if leser.isVisible {
            modell.stop()
            editor?.orderOut(nil)
            leser.orderOut(nil)
        } else {
            leser.orderFrontRegardless()
        }
    }

    /// Doppelklick auf die App oder die Verknüpfung, während sie schon läuft.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        leser.orderFrontRegardless()
        return false
    }

    private func skriptOeffnen() {
        // Schon offen oder früher geöffnet: dasselbe Fenster nach vorne holen, Position bleibt.
        if let editor {
            NSApp.activate()
            editor.makeKeyAndOrderFront(nil)
            return
        }
        let fenster = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 440),
                               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        fenster.title = "Skript"
        fenster.sharingType = .none
        fenster.isReleasedWhenClosed = false
        fenster.contentView = NSHostingView(rootView: SkriptAnsicht(modell: modell))
        // Gleiche Ebene wie die Anzeige, sonst verschwindet die Titelleiste darunter.
        fenster.level = .floating
        let schirm = (leser.screen ?? NSScreen.main!).visibleFrame
        fenster.setFrameOrigin(NSPoint(x: leser.frame.midX - fenster.frame.width / 2,
                                       y: max(schirm.minY, leser.frame.minY - fenster.frame.height - 10)))
        editor = fenster
        NSApp.activate()
        fenster.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        modell.stop()
        NSApp.terminate(nil)
    }
}

@main struct SprechzettelMacApp: App {
    @NSApplicationDelegateAdaptor(Delegierter.self) private var delegierter

    var body: some Scene {
        Settings { EmptyView() }
    }
}
