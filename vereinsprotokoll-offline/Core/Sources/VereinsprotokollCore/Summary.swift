import Foundation

/// Removes the noise of spoken German ("äh", "ähm", "also", "genau") from transcribed sentences.
public enum Filler {
    /// Hesitation sounds, removed wherever they stand.
    static let sounds = Rx.make("(,\\s*)?\\b(?:äh+m?|ähm|öh+m?|ehm|hm+|mhm|hmm)\\b(\\s*,)?")
    /// Fillers removed anywhere.
    static let anywhere = Rx.make("(,\\s*)?\\b(?:sozusagen|quasi|irgendwie|gell)\\b(\\s*,)?")
    /// Fillers removed only at the start of a sentence, repeatedly ("Also, äh, genau, ...").
    /// "so", "gut", "ja", "nun" only when a comma follows ("So, ..."), because "So wurde beschlossen" is content.
    static let leading = Rx.make("^(?:\\s*(?:(?:also|genau|okay|ok|na ja|naja|ach so|und zwar)\\b\\s*[,.]?|(?:ja|gut|so|nun|tja)\\s*[,.])\\s*)+")

    /// Removes each match; when the filler stood between two commas ("Euro, äh, das"), one comma stays.
    static func remove(_ rx: NSRegularExpression, from s: String) -> String {
        var out = s
        for m in Rx.matches(rx, in: s).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            let both = m.range(at: 1).location != NSNotFound && m.range(at: 2).location != NSNotFound
            out.replaceSubrange(r, with: both ? ", " : " ")
        }
        return out
    }

    public static func strip(_ sentence: String) -> String {
        var s = sentence
        s = remove(sounds, from: s)
        s = remove(anywhere, from: s)
        // Leading fillers, but keep "Ja" when it is the whole answer ("Ja, ich nehme die Wahl an" → "Ich nehme …").
        let stripped = leading.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        if stripped.trimmingCharacters(in: .whitespacesAndNewlines).count > 1 { s = stripped }
        // Tidy spaces and commas left behind.
        while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }
        s = s.replacingOccurrences(of: " ,", with: ",").replacingOccurrences(of: ",,", with: ",")
            .replacingOccurrences(of: " .", with: ".").replacingOccurrences(of: ",.", with: ".")
        s = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",")))
        if let first = s.first, first.isLowercase { s = first.uppercased() + s.dropFirst() }
        return s
    }
}

/// The stand-in summary when Apple's on-device model is not available: the most informative sentences of a TOP,
/// cleaned of fillers, in their original order. No AI, fully predictable.
public enum ExtractiveSummarizer {
    static let stopwords: Set<String> = [
        "aber", "alle", "allem", "allen", "aller", "alles", "also", "auch", "auf", "aus", "bei", "beim", "bin", "bis",
        "bitte", "da", "dabei", "damit", "dann", "das", "dass", "dem", "den", "denn", "der", "des", "die", "dies",
        "diese", "diesem", "diesen", "dieser", "dieses", "doch", "dort", "du", "durch", "ein", "eine", "einem", "einen",
        "einer", "eines", "einfach", "er", "es", "etwa", "etwas", "euch", "euer", "eure", "für", "ganz", "gar", "gibt",
        "genau", "gerade", "gesagt", "gut", "habe", "haben", "hat", "hatte", "hätte", "halt", "hier", "ich", "ihr",
        "ihre", "im", "immer", "in", "ist", "ja", "jetzt", "kann", "kein", "keine", "können", "machen", "mal", "man",
        "mehr", "mein", "meine", "mit", "muss", "müssen", "nach", "natürlich", "nicht", "noch", "nun", "nur", "ob",
        "oder", "ohne", "schon", "sehr", "sein", "seine", "sich", "sie", "sind", "so", "sollen", "sollte", "sozusagen",
        "über", "um", "und", "uns", "unser", "unsere", "vom", "von", "vor", "war", "waren", "was", "weil", "wenn",
        "wer", "werden", "wie", "wieder", "wir", "wird", "wirklich", "wo", "wurde", "wurden", "zu", "zum", "zur",
        "zwar", "dann", "danke", "vielen", "dank", "okay", "äh", "ähm", "denke", "glaube", "würde", "würden",
        "eben", "eigentlich", "irgendwie", "quasi", "mhm", "gell", "kurz", "frau", "herr", "herrn", "leider",
    ]

    /// Words that usually carry the substance of a club meeting.
    static let substance = Rx.make("\\b(?:antrag|beschl|beitrag|umlage|kosten|euro|€|prozent|%|kasse|haushalt|wahl|gewählt|entlast|satzung|termin|frist|bericht|mitglieder|vertrag|pacht|rechnung|angebot|investition|zuschuss|förder)")
    static let procedural = Rx.make("^(?:gibt es|hat jemand|noch fragen|wortmeldungen|wer ist|wer stimmt|wer enthält|danke|vielen dank|so,|gut,|kommen wir|dann kommen|weiter mit|nächster punkt)")

    static func tokens(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    /// Up to `maxSentences` sentences, in the order they were said.
    public static func summarize(_ text: String, maxSentences: Int = 3) -> String {
        guard maxSentences > 0 else { return "" }
        let sentences = SentenceSplitter.split(text).map(Filler.strip).filter { !$0.isEmpty }
        guard !sentences.isEmpty else { return "" }

        // Term frequency over the whole TOP: words that come up again and again are what it is about.
        var tf: [String: Int] = [:]
        let tokenized = sentences.map(tokens)
        for words in tokenized {
            for w in Set(words) where w.count >= 4 && !stopwords.contains(w) { tf[w, default: 0] += 1 }
        }

        var scored: [(index: Int, score: Double)] = []
        for (i, words) in tokenized.enumerated() {
            let s = sentences[i]
            let content = words.filter { $0.count >= 4 && !stopwords.contains($0) }
            if words.count < 5 || content.count < 2 { continue }
            var score = 0.0
            for w in Set(content) { score += 1 + 0.5 * log(Double(tf[w] ?? 1)) }
            // Mild length normalisation: long sentences in speech often carry the figures.
            score /= pow(Double(words.count), 0.4)
            // Figures, amounts and dates are what minutes are read for.
            let figures = words.filter { w in w.first?.isNumber == true || (w.count > 4 && GermanNumbers.words[w] != nil) }.count
            if figures > 0 { score += 0.4 + 0.35 * Double(min(figures, 4)) }
            if Rx.contains(substance, s) { score += 0.5 }
            if s.hasSuffix("?") { score -= 0.8 }
            if Rx.contains(procedural, s) { score -= 0.7 }
            if words.count > 45 { score -= 0.3 }
            scored.append((i, score))
        }
        if scored.isEmpty {
            // Only short sentences: keep the longest ones.
            let ranked = sentences.enumerated().sorted { $0.element.count > $1.element.count }.prefix(maxSentences)
            return ranked.sorted { $0.offset < $1.offset }.map { finish($0.element) }.joined(separator: " ")
        }

        var chosen: [Int] = []
        for candidate in scored.sorted(by: { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }) {
            if chosen.count >= maxSentences { break }
            let words = Set(tokenized[candidate.index])
            let duplicate = chosen.contains { other in
                let o = Set(tokenized[other])
                let inter = Double(words.intersection(o).count)
                let union = Double(words.union(o).count)
                return union > 0 && inter / union > 0.6
            }
            if !duplicate { chosen.append(candidate.index) }
        }
        return chosen.sorted().map { finish(sentences[$0]) }.joined(separator: " ")
    }

    static func finish(_ s: String) -> String {
        guard let last = s.last else { return s }
        return ".!?".contains(last) ? s : s + "."
    }
}

/// Text sent to Apple's on-device model. Built here so it can be tested and stays the same on every device.
public enum SummaryPrompt {
    /// Keep the prompt well inside the model's context window (about 4,000 tokens).
    public static let maxTranscriptCharacters = 6_000

    public static let instructions = """
    Du schreibst Vereinsprotokolle auf Deutsch. Fasse zusammen, was zu einem Tagesordnungspunkt gesagt wurde: \
    2 bis 4 sachliche Sätze im Präteritum (wie in einem Protokoll: „Der Kassenwart berichtete …“), in der dritten Person, ohne Wertung, ohne Anrede, ohne Aufzählungszeichen. \
    Nenne Zahlen, Beträge, Termine und Namen genau so, wie sie im Text stehen. Erfinde nichts, was nicht im Text \
    steht. Abstimmungsergebnisse nicht wiederholen, sie stehen getrennt im Protokoll.
    """

    /// The prompt for one TOP. Long transcripts are reduced to their most informative sentences first.
    public static func prompt(title: String, transcript: String) -> String {
        var text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > maxTranscriptCharacters {
            text = ExtractiveSummarizer.summarize(text, maxSentences: 30)
            if text.count > maxTranscriptCharacters { text = String(text.prefix(maxTranscriptCharacters)) }
        }
        return "Tagesordnungspunkt: \(title)\n\nMitschrift (automatisch erkannt, kann Fehler enthalten):\n\(text)"
    }
}
