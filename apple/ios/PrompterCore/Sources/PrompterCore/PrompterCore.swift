import Foundation

/// Macht aus einem Wort eine vergleichbare Form: klein, ohne Satzzeichen, ß als ss.
public enum Normalizer {
    public static func normalize(_ word: String) -> String {
        let lowered = word.lowercased().replacingOccurrences(of: "ß", with: "ss")
        return String(lowered.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Zerlegt erkannten Sprechtext in normalisierte Wörter.
    public static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { normalize(String($0)) }.filter { !$0.isEmpty }
    }
}

/// Ein Wort des Skripts, wie es angezeigt wird, plus seine vergleichbare Form.
public struct Token: Equatable, Sendable {
    public var text: String
    public var norm: String
    public var paragraphStart: Bool
    /// Regieanweisung in [eckigen Klammern]: wird angezeigt, aber nicht gesprochen.
    public var cue = false
    /// Sekunden, die der Text anhält ([Pause 3]); 0 = keine Pause.
    public var pause = 0
}

public enum Tokenizer {
    public static func tokenize(_ script: String) -> [Token] {
        var tokens: [Token] = []
        let paragraphs = script.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for paragraph in paragraphs where !paragraph.isEmpty {
            var first = true
            for match in paragraph.matches(of: #/\[[^\]]*\]|[^\s\[]+|\[/#) {
                let raw = String(match.output)
                if raw.count > 1, raw.hasPrefix("["), raw.hasSuffix("]") {
                    let inner = raw.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                    var token = Token(text: inner, norm: "", paragraphStart: first, cue: true)
                    if let pause = inner.lowercased().firstMatch(of: #/^pause\s*(\d+)?/#) {
                        token.pause = min(60, pause.output.1.flatMap { Int($0) } ?? 2)
                    }
                    tokens.append(token)
                    first = false
                    continue
                }
                let norm = Normalizer.normalize(raw)
                if norm.isEmpty, !first, !tokens.isEmpty {
                    tokens[tokens.count - 1].text += " " + raw   // z.B. Gedankenstrich ans vorherige Wort
                    continue
                }
                tokens.append(Token(text: raw, norm: norm, paragraphStart: first))
                first = false
            }
        }
        return tokens
    }
}

/// Findet, bis wohin im Skript gesprochen wurde. Bewegt sich nie rückwärts
/// und sucht nur ein kurzes Stück voraus, damit Versprecher nicht springen lassen.
public struct ScriptMatcher: Sendable {
    /// Nur die gesprochenen Wörter; `indices` sagt, wo jedes davon im Skript steht.
    public let words: [String]
    let indices: [Int]
    let count: Int
    public let window: Int
    let tailLength = 4

    public init(tokens: [Token], window: Int = 30) {
        self.indices = tokens.indices.filter { !tokens[$0].cue }
        self.words = indices.map { tokens[$0].norm }
        self.count = tokens.count
        self.window = window
    }

    /// - Parameters:
    ///   - position: Anzahl bereits gelesener Wörter (Index des nächsten Worts).
    ///   - spoken: zuletzt erkannte Wörter, normalisiert, ältestes zuerst.
    /// - Returns: neue Position, nie kleiner als `position`.
    public func advance(from position: Int, spoken: [String]) -> Int {
        let read = indices.prefix { $0 < position }.count
        let reached = advanceWords(from: read, spoken: spoken)
        guard reached > read else { return position }
        // Zeigt auf das nächste gesprochene Wort, damit Anweisungen dazwischen als erledigt gelten.
        return reached < indices.count ? indices[reached] : count
    }

    private func advanceWords(from position: Int, spoken: [String]) -> Int {
        let tail = Array(spoken.suffix(tailLength))
        guard !tail.isEmpty, position < words.count else { return position }
        let end = min(words.count, position + window)
        var best: (j: Int, k: Int)?
        for j in position..<end {
            var k = 0
            while k < tail.count, j - k >= 0, Self.similar(words[j - k], tail[tail.count - 1 - k]) { k += 1 }
            // Zwei Wörter reichen nur für kleine Schritte, grössere Sprünge brauchen drei.
            let jump = j - position
            let enough = k >= 3 || (k == 2 && jump <= 3) || (k == 1 && jump == 0)
            if enough, k > (best?.k ?? 0) { best = (j, k) }
        }
        guard let best else { return position }
        return max(position, best.j + 1)
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a == b { return true }
        if min(a.count, b.count) >= 4, a.hasPrefix(b) || b.hasPrefix(a) { return true }
        if min(a.count, b.count) >= 5, abs(a.count - b.count) <= 1, levenshtein(a, b) <= 1 { return true }
        return false
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}

public enum Tempo {
    /// 100 % entspricht etwa 0.4 Zeilen pro Sekunde, ein ruhiges Sprechtempo.
    public static func pointsPerSecond(percent: Double, lineHeight: Double) -> Double {
        lineHeight * 0.4 * percent / 100
    }
}
