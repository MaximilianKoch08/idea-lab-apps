import Foundation

/// Tidies text recognised from photos (OCR) or pulled out of PDFs before it becomes a note.
public enum TextCleanup {
    public struct Result: Equatable, Sendable {
        public var text: String
        /// Index of the first line of each page in `text` (split by newline).
        public var pageStarts: [Int]
    }

    /// Cleans every page, drops lines repeated as header or footer on most pages, and joins the pages.
    /// `headers`: the pages may carry running headers (PDF, scans). Slides don't, their repeated titles are content.
    public static func clean(pages: [String], headers: Bool = true) -> Result {
        var pageLines = pages.map(cleanLines)
        if headers, pages.count >= 3 {
            let repeated = repeatedEdgeLines(pageLines)
            if !repeated.isEmpty {
                pageLines = pageLines.map { lines in
                    let kept = lines.enumerated().filter { i, line in isTask(line) || !repeated.contains(edgeKey(line, isTop: i < 2)) }.map(\.element)
                    // A page with nothing but such a line: better the header than an empty page.
                    return kept.isEmpty ? lines : kept
                }
            }
        }
        var all: [String] = []
        var starts: [Int] = []
        for lines in pageLines {
            starts.append(all.count)
            all += lines
        }
        return Result(text: all.joined(separator: "\n"), pageStarts: starts)
    }

    /// One page: line breaks unified, hyphenated breaks joined ("Ablei-\ntung" → "Ableitung"), whitespace
    /// collapsed, empty and page-number-only lines dropped.
    static func cleanLines(_ page: String) -> [String] {
        let raw = page.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
            .filter { !$0.isEmpty }
        var out: [String] = []
        for line in raw {
            if let last = out.last, last.count >= 2, last.hasSuffix("-"),
               last.dropLast().last?.isLetter == true, line.first?.isLowercase == true {
                out[out.count - 1] = String(last.dropLast()) + line
            } else {
                out.append(line)
            }
        }
        return out.filter { !isPageNumber($0) }
    }

    /// "12", "- 3 -", "Seite 4", "S. 4", "4 / 12", "Seite 4 von 12".
    static func isPageNumber(_ line: String) -> Bool {
        var t = line.lowercased()
        for word in ["seite", "von", "s."] { t = t.replacingOccurrences(of: word, with: " ") }
        let allowed = Set("0123456789 -–/|.")
        return t.contains(where: { $0.isNumber }) && t.allSatisfy { allowed.contains($0) } && line.count <= 20
    }

    /// "Aufgabe 2", "Kapitel 3: …", "b) Berechne …": what the page is about, even when every page starts like that.
    static func isTask(_ line: String) -> Bool {
        let low = line.lowercased()
        let words = ["aufgabe", "übung", "kapitel", "thema", "beispiel", "satz", "definition", "lemma", "frage", "teil", "station", "material",
                     "exercise", "task", "chapter", "example"]
        for w in words where low.hasPrefix(w) {
            if low.dropFirst(w.count).first(where: { !$0.isWhitespace })?.isNumber == true { return true }
        }
        let start = Array(low.prefix(3))
        return start.count == 3 && start[0].isLetter && start[1] == ")" && start[2] == " "
    }

    /// Compared without digits, so "Analysis – Folie 3" and "Analysis – Folie 4" count as the same footer. At the top
    /// of a page a number says what it is about ("Übungsblatt 3", "Vorlesung 7"), unless it is plainly a page number.
    static func edgeKey(_ line: String, isTop: Bool = false) -> String {
        let low = line.lowercased()
        let counts = !isTop || low.range(of: #"\b(seite|folie|page|s\.)\s*\d|\d\s*(/|von)\s*\d"#, options: .regularExpression) != nil
        return (counts ? low.filter { !$0.isNumber } : low).trimmingCharacters(in: .whitespaces)
    }

    /// Lines among the first or last two of a page that come back on at least 60 % of the pages.
    static func repeatedEdgeLines(_ pages: [[String]]) -> Set<String> {
        var counts: [String: Int] = [:]
        for lines in pages {
            let top = lines.prefix(2).filter { !isTask($0) }.map { edgeKey($0, isTop: true) }
            let bottom = lines.dropFirst(2).suffix(2).filter { !isTask($0) }.map { edgeKey($0) }
            for e in Set((top + bottom).filter { $0.count >= 3 }) { counts[e, default: 0] += 1 }
        }
        let needed = max(3, Int((Double(pages.count) * 0.6).rounded(.up)))
        return Set(counts.filter { $0.value >= needed }.keys)
    }
}

/// Links into the app, used by the widget: faecher://termin/<id>.
public enum DeepLink {
    public static let scheme = "faecher"

    public static func deadline(_ id: UUID) -> URL {
        URL(string: "\(scheme)://termin/\(id.uuidString)")!
    }

    public static func deadlineID(from url: URL) -> UUID? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "termin" else { return nil }
        let rest = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return UUID(uuidString: rest)
    }
}
