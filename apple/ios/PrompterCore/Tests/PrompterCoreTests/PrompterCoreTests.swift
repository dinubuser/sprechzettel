import Testing
@testable import PrompterCore

@Suite struct NormalizerTests {
    @Test func lowercasesAndStripsPunctuation() {
        #expect(Normalizer.normalize("„Mehr“.") == "mehr")
        #expect(Normalizer.normalize("Leben!") == "leben")
    }

    @Test func keepsUmlautsAndFoldsEszett() {
        #expect(Normalizer.normalize("Grüsse") == "grüsse")
        #expect(Normalizer.normalize("Straße") == "strasse")
    }

    @Test func removesHyphenInsideWord() {
        #expect(Normalizer.normalize("Timer-Taste") == "timertaste")
    }

    @Test func dashAloneIsEmpty() {
        #expect(Normalizer.normalize("–") == "")
    }

    @Test func spokenWordsSplitOnSpaces() {
        #expect(Normalizer.words("Ich war zufrieden, mit meinem Job") == ["ich", "war", "zufrieden", "mit", "meinem", "job"])
    }
}

@Suite struct TokenizerTests {
    @Test func mergesDashIntoPreviousToken() {
        let t = Tokenizer.tokenize("zufrieden – mit")
        #expect(t.map(\.text) == ["zufrieden –", "mit"])
        #expect(t.map(\.norm) == ["zufrieden", "mit"])
    }

    @Test func marksParagraphStarts() {
        let t = Tokenizer.tokenize("Eins zwei.\n\nDrei")
        #expect(t.map(\.paragraphStart) == [true, false, true])
    }
}

@Suite struct ScriptMatcherTests {
    let matcher = ScriptMatcher(tokens: Tokenizer.tokenize(
        "Weisst du ich war eigentlich nie auf der Suche nach mehr. Ich war zufrieden mit meinem Job."))

    @Test func firstWordAdvances() {
        #expect(matcher.advance(from: 0, spoken: ["weisst"]) == 1)
    }

    @Test func advancesToEndOfSpokenPhrase() {
        #expect(matcher.advance(from: 0, spoken: ["weisst", "du", "ich", "war"]) == 4)
    }

    @Test func toleratesMisrecognizedWord() {
        // "eigentlich" falsch erkannt, danach wieder im Takt
        #expect(matcher.advance(from: 4, spoken: ["eigentlicht", "nie", "auf"]) == 7)
    }

    @Test func ignoresSingleUnrelatedWord() {
        #expect(matcher.advance(from: 4, spoken: ["äh"]) == 4)
    }

    @Test func neverMovesBackwards() {
        // "ich war" steht auch bei Wort 2..3, darf nicht zurückspringen
        #expect(matcher.advance(from: 12, spoken: ["ich", "war"]) == 13)
        #expect(matcher.advance(from: 15, spoken: ["weisst", "du"]) == 15)
    }

    @Test func skipsAheadWithinWindow() {
        #expect(matcher.advance(from: 0, spoken: ["zufrieden", "mit", "meinem"]) == 16)
    }

    @Test func twoWordsDoNotJumpFar() {
        // bereits gelesenes "ich war" darf nicht zum späteren "ich war" springen
        #expect(matcher.advance(from: 4, spoken: ["weisst", "du", "ich", "war"]) == 4)
        #expect(matcher.advance(from: 0, spoken: ["mit", "meinem"]) == 0)
    }

    @Test func doesNotJumpBeyondWindow() {
        let long = ScriptMatcher(tokens: Tokenizer.tokenize(
            (Array(repeating: "bla", count: 40) + ["ziel", "wort"]).joined(separator: " ")))
        #expect(long.advance(from: 0, spoken: ["ziel", "wort"]) == 0)
    }

    @Test func prefixOfPartialResultMatches() {
        #expect(matcher.advance(from: 0, spoken: ["weisst", "du", "ich", "war", "eigentl"]) == 5)
    }

    @Test func stopsAtEnd() {
        #expect(matcher.advance(from: 16, spoken: ["meinem", "job"]) == 17)
    }
}

@Suite struct TempoTests {
    @Test func scalesWithPercentAndLineHeight() {
        #expect(Tempo.pointsPerSecond(percent: 100, lineHeight: 50) == 20)
        #expect(Tempo.pointsPerSecond(percent: 50, lineHeight: 50) == 10)
    }
}

@Suite struct RegieTests {
    let tokens = Tokenizer.tokenize("[lächeln] Hallo zusammen. [Pause 3]\nHeute [das Produkt zeigen] geht es los.")

    @Test func bracketsBecomeCues() {
        #expect(tokens.filter(\.cue).map(\.text) == ["lächeln", "Pause 3", "das Produkt zeigen"])
        #expect(tokens.filter(\.cue).map(\.pause) == [0, 3, 0])
        #expect(Tokenizer.tokenize("[pause]")[0].pause == 2)
        #expect(Tokenizer.tokenize("a [offen b").count == 3)
    }

    @Test func voiceFollowSkipsCues() {
        let matcher = ScriptMatcher(tokens: tokens)
        // Erstes Wort: die Anweisung davor hält nicht auf, Ziel ist das nächste gesprochene Wort.
        #expect(matcher.advance(from: 0, spoken: ["hallo"]) == 2)
        #expect(matcher.advance(from: 2, spoken: ["hallo", "zusammen"]) == 4)
        // Über eine Anweisung mitten im Satz hinweg.
        #expect(matcher.advance(from: 4, spoken: ["zusammen", "heute", "geht"]) == 7)
        #expect(tokens[7].text == "es")
    }
}
