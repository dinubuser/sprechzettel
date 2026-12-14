// Prüft, ob Zoom ein Fenster mit sharingType = .none mitfilmt.
// Bauen: swiftc Testfenster.swift -o <Ausgabe ausserhalb des Projekts>
import AppKit

final class Ende: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let ende = Ende()
app.delegate = ende
app.setActivationPolicy(.accessory)

let schirm = NSScreen.main!.visibleFrame

func fenster(_ text: String, farbe: NSColor, versteckt: Bool, y: CGFloat) -> NSPanel {
    let groesse = NSSize(width: 520, height: 90)
    let p = NSPanel(contentRect: NSRect(x: schirm.midX - groesse.width / 2, y: y, width: groesse.width, height: groesse.height),
                    styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
    p.level = .floating
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.sharingType = versteckt ? .none : .readOnly
    let l = NSTextField(labelWithString: text)
    l.font = .boldSystemFont(ofSize: 30)
    l.textColor = .white
    l.alignment = .center
    l.frame = NSRect(x: 0, y: 24, width: groesse.width, height: 40)
    p.contentView?.wantsLayer = true
    p.contentView?.layer?.backgroundColor = farbe.cgColor
    p.contentView?.addSubview(l)
    p.orderFrontRegardless()
    return p
}

let a = fenster("A: soll UNSICHTBAR sein", farbe: .systemRed, versteckt: true, y: schirm.maxY - 100)
let b = fenster("B: Kontrolle, sichtbar", farbe: .systemBlue, versteckt: false, y: schirm.maxY - 230)
app.run()
