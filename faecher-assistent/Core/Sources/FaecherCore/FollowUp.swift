import Foundation

/// A conversation is one train of thought, also when it goes on the next day: a new one is a new chat.
/// "Und wie geht das bei e-Funktionen?" only makes sense with the question before it. The previous *question* is
/// carried along, never the previous answer: an answer may already hold a mistake, and the notes are the only source.
public enum FollowUp {
    static let openers: Set<String> = ["und", "aber", "oder", "also", "warum", "wieso", "weshalb", "nochmal", "genauer", "wozu"]
    static let references: Set<String> = [
        "dabei", "damit", "davon", "dafür", "dazu", "daran", "daraus", "dadurch", "darin", "darauf", "dagegen",
        "ihn", "ihm", "ihr", "ihre", "ihren", "dessen", "deren", "dies", "hier", "dort",
    ]
    /// Pronouns, unless a noun follows ("das Optimum").
    static let articles: Set<String> = ["das", "der", "die", "den", "dem", "dieser", "diese", "dieses", "diesen", "diesem"]

    /// The question before this one when this one leans on it, else nil. `messages`: the subject's chat before `question`.
    public static func context(for question: String, in messages: [ChatMessage], now: Date) -> String? {
        let asked = messages.filter { $0.role == .student && $0.at <= now }.sorted { $0.at < $1.at }.map(\.text)
        guard var text = asked.last?.trimmingCharacters(in: .whitespacesAndNewlines), leansOnContext(question) else { return nil }
        // "Wann ist die Matheklausur?" – "Und in Englisch?" – "Und in Bio?": the first one says what is asked.
        if leansOnContext(text), let first = asked.last(where: { !leansOnContext($0) }), DateQuestion.classify(first) == .dates { text = first }
        return text.isEmpty || text.count > 300 ? nil : text
    }

    static func leansOnContext(_ question: String) -> Bool {
        let content = NotesSearchTutor.queryTerms(question).count
        if content == 0 { return true }
        guard content <= 3 else { return false }
        let words = question.components(separatedBy: CharacterSet.letters.union(.decimalDigits).inverted).filter { !$0.isEmpty }
        if let first = words.first?.lowercased(), openers.contains(first) || words.count <= 3 && ["in", "für", "bei", "am"].contains(first) { return true }
        // "Wie berechnet man es?", but not "Welche Vitamine gibt es?".
        if words.count > 1, words.last?.lowercased() == "es", !["gibt", "gab", "geht", "ging"].contains(words[words.count - 2].lowercased()) { return true }
        for (i, w) in words.enumerated() {
            let low = w.lowercased()
            if references.contains(low) { return true }
            if articles.contains(low) {
                let next = i + 1 < words.count ? words[i + 1] : ""
                if next.isEmpty || next.first?.isLowercase == true && !isAdjectiveBeforeNoun(words, at: i + 1) { return true }
            }
        }
        return false
    }

    /// "die nächste Klausur": a lowercase word directly before a noun belongs to the noun.
    private static func isAdjectiveBeforeNoun(_ words: [String], at i: Int) -> Bool {
        i + 1 < words.count && words[i + 1].first?.isUppercase == true && ["e", "en", "er", "es", "em"].contains { words[i].hasSuffix($0) }
    }
}
