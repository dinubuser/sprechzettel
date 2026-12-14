# Sprechzettel

*A free teleprompter that follows your voice. Runs in the browser, on Mac and on iPhone. UI in German.*

**Sprechzettel ist ein Teleprompter, der mitläuft, während du sprichst.** Du liest deinen Text ab, und er scrollt in deinem Tempo mit. Gedacht für Videos, Zoom-Aufnahmen, Webinare und Vorträge.

## Sofort ausprobieren

**https://dinubuser.github.io/sprechzettel/**

Nichts installieren, kein Konto. Am besten in **Chrome** oder **Edge** am Computer. Beim ersten Öffnen führt dich eine kurze Anleitung durch.

## Was er kann

- **Stimme folgen:** Der Text scrollt, so weit du gelesen hast. Alternativ mit fester Geschwindigkeit.
- **Schwebendes Lesefenster:** ein kleines Fenster, das über anderen Fenstern bleibt. Schieb es direkt unter die Kamera.
- **Regieanweisungen:** `[lächeln]` oder `[in die Kamera schauen]` erscheinen farbig und werden beim Mitlaufen übersprungen.
- **Pausen:** `[Pause 3]` hält den Text drei Sekunden an.
- **Import:** `.txt` und `.md` Dateien.
- Sprachen in der Web-App: Deutsch (Schweiz und Deutschland) und Englisch.

Beispiel:

```
[in die Kamera schauen] Hallo zusammen.
Heute zeige ich euch drei Dinge. [Pause 2]
[lächeln] Los geht's.
```

## Bedienung

| Aktion | Web-App | Mac-App |
|---|---|---|
| Start und Pause | Leertaste | ⌃⌥P |
| Von vorne | R | ⌃⌥R |
| Tempo | Pfeil hoch und runter | ⌃⌥↑ und ⌃⌥↓ |
| Fenster aus- und einblenden | | ⌃⌥H |

Die Tasten der Mac-App gelten auch, während ein anderes Programm im Vordergrund ist.

## Gut zu wissen

- **Bildschirm teilen:** Das schwebende Fenster der Web-App ist mit zu sehen, wenn du den ganzen Bildschirm teilst. Teile nur das einzelne Programmfenster.
- **Vollbild:** Das Fenster der Web-App folgt nicht in Programme im Vollbild. Lass Zoom im normalen Fenster.
- **Browser:** Safari und Firefox haben das schwebende Fenster nicht.
- **Datenschutz:** Dein Text bleibt in deinem Browser. Für «Stimme folgen» nutzt die Web-App die Spracherkennung des Browsers. Chrome kann den Ton dafür an Google senden. Bei fester Geschwindigkeit braucht es kein Mikrofon.
- Mach vor der ersten echten Aufnahme eine kurze Testaufnahme.

## Apps für Mac und iPhone (selber bauen)

Im Ordner [`apple/`](apple/) liegt der Quellcode. Fertige Downloads gibt es nicht, dafür braucht es ein kostenpflichtiges Apple-Entwicklerprogramm.

- **Mac** (macOS 15 oder neuer): schwebendes Fenster, auch über Vollbild-Programmen gedacht, globale Tastenkürzel, Symbol in der Menüleiste.
- **iPhone** (iOS 18 oder neuer): Skripte in Ordnern, Teleprompter vor der Kamera, Videoaufnahme.

So baust du sie (Mac mit Xcode nötig):

```bash
brew install xcodegen
cd apple/ios
xcodegen generate
open Sprechzettel.xcodeproj
```

In Xcode unter «Signing & Capabilities» dein Team wählen, dann das Schema **SprechzettelMac** (Mac) oder **Sprechzettel** (iPhone) starten.

**Mac und Bildschirmfreigabe:** Die Mac-App bittet das System, ihr Fenster nicht mitaufzunehmen. Getestet ist das nur mit Zoom (ganzer Bildschirm) auf einem Mac. macOS garantiert es nicht für jedes Programm. Mit `apple/mac/test/Testfenster.swift` kannst du es bei dir prüfen.

## Entwickeln

```bash
node test.js                          # Tests der Web-Logik
cd apple/ios/PrompterCore && swift test   # Tests der Apple-Logik
python3 -m http.server 8000           # Web-App lokal unter http://localhost:8000
```

## Lizenz

[MIT](LICENSE). Du darfst den Code frei nutzen, ändern und weitergeben.
