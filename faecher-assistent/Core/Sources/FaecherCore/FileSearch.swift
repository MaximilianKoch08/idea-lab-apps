import Foundation

/// One place found by the search field: a file, or one page of it.
public struct SearchHit: Hashable, Identifiable, Sendable {
    public var noteID: UUID
    /// 1-based, nil when the file has no pages or only its name matches.
    public var page: Int?
    /// The line around the first match, cut to size. Empty when only the name matches.
    public var snippet: String
    /// On the last hit shown of a file: how many further pages of it match.
    public var more = 0
    /// Handwriting that only looks like it: a letter or two were read differently.
    public var isSimilar = false

    public var id: String { "\(noteID)-\(page ?? 0)" }

    public init(noteID: UUID, page: Int?, snippet: String) {
        self.noteID = noteID
        self.page = page
        self.snippet = snippet
    }
}

/// The search field over all files: names, typed text, PDFs, pictures and handwriting that was read. Every word has
/// to be there (in the page or the file's name), parts of words count, capitals and umlaut dots don't matter.
public enum FileSearch {
    /// "Übung" and "ubung" are the same. The number of characters stays, so positions carry over.
    static func fold(_ s: String) -> String {
        // Most lines are plain letters, and there can be tens of thousands of lines.
        if s.utf8.allSatisfy({ $0 < 128 && $0 != 13 }) { return s.lowercased() }
        return String(s.map { c -> Character in
            if let a = c.asciiValue, a != 10 { return a >= 65 && a <= 90 ? Character(UnicodeScalar(a + 32)) : c }
            let f = String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            return f.count == 1 ? Character(f) : c
        })
    }

    static func words(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty }
    }

    /// Best first: files whose name matches, then the most recently used. At most `perFile` pages of one file, except
    /// of those in `whole`.
    public static func hits(_ query: String, in notes: [Note], perFile: Int = 3, whole: Set<UUID> = [], limit: Int = 60) -> [SearchHit] {
        let words = words(query)
        guard !words.isEmpty else { return [] }
        var named: [SearchHit] = [], rest: [SearchHit] = [], alike: [SearchHit] = []
        for n in notes.sorted(by: { $0.lastTouched > $1.lastTouched }) {
            let title = fold(n.title)
            let inBody = words.filter { !title.contains($0) }
            var found: [SearchHit] = [], similar: [SearchHit] = []
            for (page, lines) in pages(of: n) {
                let folded = lines.map(fold)
                // With all words in the name, the page still has to have one of them to be shown itself.
                let wanted = inBody.isEmpty ? words : inBody
                let there = wanted.filter { w in folded.contains { $0.contains(w) } }
                guard inBody.isEmpty ? !there.isEmpty : there.count == wanted.count else {
                    if let line = handwritten(wanted.filter { !there.contains($0) }, page: page, of: n) {
                        var h = SearchHit(noteID: n.id, page: (n.pageCount ?? 0) > 1 ? page : nil, snippet: snippet(line, []))
                        h.isSimilar = true
                        similar.append(h)
                    }
                    continue
                }
                guard found.count < perFile || whole.contains(n.id) else { found[found.count - 1].more += 1; continue }
                // The line with the most of the words.
                let best = folded.indices.max { a, b in count(there, folded[a]) < count(there, folded[b]) }!
                found.append(SearchHit(noteID: n.id, page: (n.pageCount ?? 0) > 1 ? page : nil, snippet: snippet(lines[best], there)))
            }
            if inBody.isEmpty {
                named += found.isEmpty ? [SearchHit(noteID: n.id, page: nil, snippet: "")] : found
            } else {
                rest += found
                alike += similar.prefix(whole.contains(n.id) ? .max : perFile)
            }
            if named.count >= limit { break }
        }
        return Array((named + rest + alike).prefix(limit))
    }

    /// The handwritten line that fits when every word is in the page's handwriting, read a little differently. When only
    /// another reading fits, that one: then one sees why the page is there.
    static func handwritten(_ words: [String], page: Int, of n: Note) -> String? {
        guard !words.isEmpty, let p = n.notebook?.pages, p.indices.contains(page - 1) else { return nil }
        let lines = NotebookPage.lines(p[page - 1].handwriting) + NotebookPage.lines(p[page - 1].guesses)
        guard !lines.isEmpty else { return nil }
        let folded = lines.map { fold($0).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty } }
        var best: Int?
        for w in words.map({ $0.filter { $0.isLetter || $0.isNumber } }) {
            guard !w.isEmpty, let i = folded.firstIndex(where: { isLike(w, in: $0) }) else { return nil }
            best = min(best ?? i, i)
        }
        return best.map { lines[$0] }
    }

    /// Letters that belong together are often read with a gap between them ("Tan gente"), and one of six is often wrong.
    static func isLike(_ word: String, in line: [String]) -> Bool {
        if line.contains(where: { $0.contains(word) }) { return true }
        guard word.count >= 5 else { return false }
        let errors = word.count >= 13 ? 3 : word.count >= 8 ? 2 : word.count >= 6 ? 1 : 0
        let candidates = line + zip(line, line.dropFirst()).map { $0 + $1 }
        return candidates.contains { $0.count + errors >= word.count && ($0.contains(word) || isNear(word, in: $0, errors)) }
    }

    /// `word` is somewhere in `text` with at most `errors` letters wrong, missing or too many (Sellers).
    static func isNear(_ word: String, in text: String, _ errors: Int) -> Bool {
        guard errors > 0 else { return false }
        let w = Array(word), n = w.count
        var column = Array(0...n)
        for c in text {
            var diagonal = 0
            for i in 1...n {
                let above = column[i - 1], here = column[i]
                column[i] = min(diagonal + (w[i - 1] == c ? 0 : 1), min(above, here) + 1)
                diagonal = here
            }
            if column[n] <= errors { return true }
        }
        return false
    }

    /// All words are in this one text (a deadline's title).
    public static func found(_ query: String, in text: String) -> Bool {
        let words = words(query), folded = fold(text)
        return !words.isEmpty && words.allSatisfy(folded.contains)
    }

    private static func count(_ words: [String], _ line: String) -> Int { words.filter(line.contains).count }

    static func pages(of n: Note) -> [(page: Int, lines: [String])] {
        let lines = n.body.components(separatedBy: "\n")
        guard let starts = n.pageStarts, !starts.isEmpty else { return [(1, lines)] }
        return starts.indices.compactMap { i in
            let end = i + 1 < starts.count ? starts[i + 1] : lines.count
            guard starts[i] < end, end <= lines.count else { return nil }
            return (i + 1, Array(lines[starts[i]..<end]))
        }
    }

    static func snippet(_ line: String, _ words: [String], before: Int = 30, length: Int = 110) -> String {
        let chars = Array(ListEditing.withoutSign(line).split(whereSeparator: \.isWhitespace).joined(separator: " "))
        let folded = fold(String(chars))
        guard chars.count > length, let first = words.compactMap({ folded.range(of: $0)?.lowerBound }).min() else { return String(chars) }
        let at = folded.distance(from: folded.startIndex, to: first)
        var start = max(0, min(at - before, chars.count - length))
        if start > 0, let space = chars[start..<at].firstIndex(of: " ") { start = space + 1 }
        let end = min(chars.count, start + length)
        return (start > 0 ? "… " : "") + String(chars[start..<end]) + (end < chars.count ? " …" : "")
    }

    /// Where to mark the words in a text that is shown (snippets and names).
    public static func matches(_ query: String, in text: String) -> [Range<String.Index>] {
        let folded = fold(text)
        guard folded.count == text.count else { return [] }
        var out: [Range<String.Index>] = []
        for w in words(query) {
            var from = folded.startIndex
            while let r = folded.range(of: w, range: from..<folded.endIndex) {
                let a = folded.distance(from: folded.startIndex, to: r.lowerBound), n = folded.distance(from: r.lowerBound, to: r.upperBound)
                let start = text.index(text.startIndex, offsetBy: a)
                out.append(start..<text.index(start, offsetBy: n))
                from = r.upperBound
            }
        }
        return out
    }
}
