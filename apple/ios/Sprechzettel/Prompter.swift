import SwiftUI
import PrompterCore

enum PrompterMode: String, CaseIterable {
    case voice, fixed
}

/// Hält das Skript, die Lese-Position und ob der Text läuft.
@Observable final class PrompterEngine {
    private(set) var tokens: [Token]
    private var matcher: ScriptMatcher
    var position = 0
    var isRunning = false
    private(set) var resetCount = 0

    init(text: String) {
        let tokens = Tokenizer.tokenize(text)
        self.tokens = tokens
        matcher = ScriptMatcher(tokens: tokens)
    }

    func load(_ text: String) {
        tokens = Tokenizer.tokenize(text)
        matcher = ScriptMatcher(tokens: tokens)
        position = min(position, tokens.count)
    }

    func reset() {
        position = 0
        resetCount += 1
    }

    func heard(_ words: [String]) {
        position = matcher.advance(from: position, spoken: words)
    }

    /// Seltene, längere Wörter helfen der Spracherkennung.
    var vocabulary: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for token in tokens where token.norm.count >= 6 && seen.insert(token.norm).inserted {
            result.append(token.text.trimmingCharacters(in: .punctuationCharacters))
            if result.count == 100 { break }
        }
        return result
    }
}

/// Der laufende Text. Im Stimm-Modus scrollt er zum aktuellen Wort,
/// sonst mit fester Geschwindigkeit.
struct PrompterView: View {
    let engine: PrompterEngine
    var mode: PrompterMode
    var fontSize: Double
    var lineSpacing: Double
    var color: Color
    var mirrored: Bool
    var speedPercent: Double
    var onTap: () -> Void

    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var currentY: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    @State private var frames = FrameStore()
    @State private var waiting: Int?          // Pause, die gerade läuft
    @State private var secondsLeft = 0
    @State private var donePauses: Set<Int> = []

    /// Zählt eine [Pause] sichtbar herunter.
    private func hold(_ index: Int) async {
        donePauses.insert(index)
        waiting = index
        for second in stride(from: engine.tokens[index].pause, to: 0, by: -1) {
            secondsLeft = second
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { break }
        }
        waiting = nil
    }

    /// Stimm-Modus: die Pause direkt vor dem nächsten Wort, falls eine dort steht.
    private var reachedPause: Int? {
        guard engine.isRunning, mode == .voice else { return nil }
        var index = min(engine.position, engine.tokens.count) - 1
        while index >= 0, engine.tokens[index].cue {
            if engine.tokens[index].pause > 0 { return index }
            index -= 1
        }
        return nil
    }

    private struct RunKey: Equatable { var running: Bool; var speed: Double; var font: Double; var spacing: Double }

    var body: some View {
        ScrollView {
                WordFlow(wordSpacing: fontSize * 0.28, lineSpacing: lineSpacing, paragraphSpacing: fontSize * 0.7, store: frames) {
                    ForEach(Array(engine.tokens.enumerated()), id: \.offset) { index, token in
                        word(token, index: index)
                            .layoutValue(key: ParagraphStart.self, value: token.paragraphStart)
                            .id(index)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 800)
            }
            .scrollIndicators(.hidden)
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in currentY = y }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.containerSize.height }) { _, h in viewportHeight = h }
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .task(id: engine.isRunning && mode == .voice) {
                // Stimm-Modus: weich zur aktuellen Zeile gleiten statt springen.
                guard engine.isRunning, mode == .voice else { return }
                var y = currentY
                var last = Date.now
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(16))
                    let now = Date.now
                    let dt = now.timeIntervalSince(last)
                    last = now
                    let list = frames.frames
                    guard !list.isEmpty, engine.position > 0 else { continue }
                    let line = list[min(engine.position, list.count - 1)]
                    let target = max(0, 12 + line.minY - viewportHeight * 0.3)
                    y += (target - y) * min(1, dt * 2.5)
                    if abs(target - y) > 0.3 { scrollPosition.scrollTo(y: y) }
                }
            }
            .task(id: reachedPause) {
                // Hält nichts an: der Text folgt ohnehin der Stimme, der Countdown zeigt nur die Zeit.
                if let index = reachedPause, !donePauses.contains(index) { await hold(index) }
            }
            .onChange(of: engine.resetCount) {
                donePauses = []
                waiting = nil
                withAnimation { scrollPosition.scrollTo(edge: .top) }
            }
            .task(id: RunKey(running: engine.isRunning && mode == .fixed, speed: speedPercent, font: fontSize, spacing: lineSpacing)) {
                guard engine.isRunning, mode == .fixed else { return }
                let pointsPerSecond = Tempo.pointsPerSecond(percent: speedPercent, lineHeight: fontSize * 1.2 + lineSpacing)
                var y = currentY
                var last = Date.now
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(16))
                    if abs(currentY - y) > 4 { y = currentY }   // von Hand verschoben
                    // Erreicht eine [Pause] die Lesezeile oben, bleibt der Text stehen.
                    let lineHeight = fontSize * 1.2 + lineSpacing
                    if let index = engine.tokens.indices.first(where: {
                        engine.tokens[$0].pause > 0 && !donePauses.contains($0) && $0 < frames.frames.count
                            && frames.frames[$0].minY + 12 - y <= 10 + lineHeight
                    }) {
                        if frames.frames[index].minY + 12 - y < -lineHeight {
                            donePauses.insert(index)   // von Hand darüber gescrollt
                        } else {
                            await hold(index)
                            last = Date.now
                        }
                        continue
                    }
                    let now = Date.now
                    y += pointsPerSecond * now.timeIntervalSince(last)
                    last = now
                    scrollPosition.scrollTo(y: y)
                }
            }
    }

    @ViewBuilder private func word(_ token: Token, index: Int) -> some View {
        if token.cue { cue(token, index: index) } else { spokenWord(token, index: index) }
    }

    private func cue(_ token: Token, index: Int) -> some View {
        let active = waiting == index
        return Text(active ? "Pause \(secondsLeft)" : token.text)
            .font(.system(size: fontSize * 0.6, weight: .medium).italic())
            .foregroundStyle(active ? Color.black : Color.orange)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(active ? Color.orange : Color.orange.opacity(0.15)))
            .opacity(mode == .voice && index < engine.position && !active ? 0.4 : 1)
    }

    @ViewBuilder private func spokenWord(_ token: Token, index: Int) -> some View {
        let isRead = mode == .voice && index < engine.position
        let isCurrent = mode == .voice && engine.isRunning && index == engine.position
        Text(token.text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(isRead ? color.opacity(0.4) : color)
            .background {
                if isCurrent { RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.4)).padding(-3) }
            }
    }
}

struct ParagraphStart: LayoutValueKey {
    static let defaultValue = false
}

/// Merkt sich die Positionen der Wörter, damit der Stimm-Modus weich scrollen kann.
final class FrameStore {
    var frames: [CGRect] = []
}

/// Setzt Wörter wie Fliesstext, mit Abstand vor jedem Absatz.
struct WordFlow: Layout {
    var wordSpacing: CGFloat
    var lineSpacing: CGFloat
    var paragraphSpacing: CGFloat
    var store: FrameStore? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let frames = arrange(width: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews: subviews)
        store?.frames = frames
        for (index, frame) in frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let w = min(size.width, width)
            if index > 0, subview[ParagraphStart.self] {
                y += lineHeight + lineSpacing + paragraphSpacing; x = 0; lineHeight = 0
            } else if x > 0, x + w > width {
                y += lineHeight + lineSpacing; x = 0; lineHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: w, height: size.height))
            x += w + wordSpacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

/// Moduswahl, Tempo und Start/Pause/Zurück, gemeinsam für Aufnahme und Lesemodus.
struct PrompterControls: View {
    let engine: PrompterEngine
    @Binding var mode: PrompterMode
    @Binding var speed: Double
    var onToggle: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Picker("Modus", selection: $mode) {
                Text("Stimme folgen").tag(PrompterMode.voice)
                Text("Feste Geschwindigkeit").tag(PrompterMode.fixed)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                Button { engine.reset() } label: { Image(systemName: "backward.end.fill") }
                    .accessibilityLabel("Zurück zum Anfang")
                if mode == .fixed {
                    Image(systemName: "figure.walk").foregroundStyle(.secondary)
                    Slider(value: $speed, in: 40...200, step: 5)
                    Image(systemName: "figure.run").foregroundStyle(.secondary)
                    Text("\(Int(speed)) %").monospacedDigit().frame(width: 52)
                } else {
                    Text(engine.isRunning ? "Hört zu …" : "Tippe auf Start und sprich los")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                Button(action: onToggle) { Image(systemName: engine.isRunning ? "pause.fill" : "play.fill") }
                    .accessibilityLabel(engine.isRunning ? "Pause" : "Start")
            }
            .font(.title3)
        }
    }
}
