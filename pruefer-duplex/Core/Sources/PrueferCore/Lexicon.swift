import Foundation

/// Synonym list: phrase -> stems used in the case patterns. A phrase may have several words (in order, small gaps allowed).
public struct Lexicon: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public let phrase: String
        public let means: [String]
        public init(phrase: String, means: [String]) { self.phrase = phrase; self.means = means }
    }
    public let source: String
    public let entries: [Entry]
    public init(source: String, entries: [Entry]) { self.source = source; self.entries = entries }

    /// Cuts one common German ending. Deliberately small.
    static func stem(_ w: String) -> String {
        for e in ["ern", "en", "em", "er", "es", "et", "st", "e", "n", "s", "t"] where w.hasSuffix(e) && w.count - e.count >= 4 {
            return String(w.dropLast(e.count))
        }
        return w
    }
    /// Same stem, or (from six letters) a part of a compound such as "Leihrad" or "Blutplättchenhemmer".
    static func same(_ key: String, _ word: String) -> Bool {
        let k = stem(key)
        return k == stem(word) || (k.count >= 6 && word.contains(k))
    }

    func annotate(_ t: Tokens) -> Tokens {
        var out = t
        for e in entries {
            let keys = foldGerman(e.phrase).split(separator: " ").map(String.init)
            guard !keys.isEmpty else { continue }
            for i in t.words.indices where Self.same(keys[0], t.words[i]) {
                var at = i, ok = true
                for k in keys.dropFirst() {
                    guard let j = t.words.indices.first(where: { $0 > at && $0 <= at + 4 && Self.same(k, t.words[$0]) }) else { ok = false; break }
                    at = j
                }
                if ok { out.aliases[at] += e.means.map(foldGerman) }
            }
        }
        return out
    }
}
