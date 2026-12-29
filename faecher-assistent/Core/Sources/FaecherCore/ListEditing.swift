import Foundation

public enum ListKind: Equatable, Sendable { case bullet, number, todo }

/// One replacement in a text, UTF-16 positions.
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String
    public init(range: NSRange, replacement: String) {
        self.range = range
        self.replacement = replacement
    }
}

/// Lists in typed notes, as plain characters in the text: "• ", "1. ", "☐ " / "☑ ", with leading spaces kept.
public enum ListEditing {
    struct Marker: Equatable {
        var kind: ListKind
        /// Spaces before the marker.
        var indent: Int
        /// The marker with its space, without the indent.
        var length: Int
        var number: Int = 0
        var isDone = false
    }

    static func marker(in line: NSString) -> Marker? {
        var i = 0
        while i < line.length, line.character(at: i) == 32 || line.character(at: i) == 9 { i += 1 }
        let rest = line.substring(from: i) as NSString
        for (sign, kind, done) in [("• ", ListKind.bullet, false), ("- ", .bullet, false), ("☐ ", .todo, false), ("☑ ", .todo, true)]
        where rest.hasPrefix(sign) {
            return Marker(kind: kind, indent: i, length: 2, isDone: done)
        }
        var d = 0
        while d < rest.length, d < 3, (48...57).contains(rest.character(at: d)) { d += 1 }
        if d > 0, rest.length >= d + 2, rest.substring(with: NSRange(location: d, length: 2)) == ". ",
           !startsWithMonth(rest.substring(from: d + 2)) {
            return Marker(kind: .number, indent: i, length: d + 2, number: Int(rest.substring(to: d)) ?? 1)
        }
        return nil
    }

    /// "3. Oktober 1990: Deutsche Einheit" is a date, not the third item.
    static func startsWithMonth(_ s: String) -> Bool {
        let word = s.prefix { $0.isLetter }.lowercased()
        return ["januar", "jänner", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember",
                "jan", "feb", "mär", "apr", "jun", "jul", "aug", "sep", "sept", "okt", "nov", "dez"].contains(word)
    }

    /// The items below the numbered line at `location` count on from it. Last line first, like `toggle`.
    public static func renumber(_ text: String, after location: Int) -> [TextEdit] {
        let ns = text as NSString
        let first = line(in: ns, at: location)
        guard let m = marker(in: ns.substring(with: first) as NSString), m.kind == .number else { return [] }
        var edits: [TextEdit] = []
        var number = m.number, at = first.location + first.length + 1
        while at < ns.length {
            let r = line(in: ns, at: at)
            guard let next = marker(in: ns.substring(with: r) as NSString), next.kind == .number, next.indent == m.indent else { break }
            number += 1
            if next.number != number {
                edits.append(TextEdit(range: NSRange(location: r.location + next.indent, length: next.length), replacement: "\(number). "))
            }
            at = r.location + r.length + 1
        }
        return edits.reversed()
    }

    /// The line around `location` without its line break.
    static func line(in text: NSString, at location: Int) -> NSRange {
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: min(location, text.length), length: 0))
        return NSRange(location: start, length: contentsEnd - start)
    }

    /// Return inside a list: the next line continues it; on an empty item it ends the list. nil: a normal return.
    public static func returnPressed(_ text: String, selection: NSRange) -> TextEdit? {
        let ns = text as NSString
        guard selection.location + selection.length <= ns.length else { return nil }
        let line = line(in: ns, at: selection.location)
        let content = ns.substring(with: line) as NSString
        guard let m = marker(in: content), selection.location >= line.location + m.indent + m.length else { return nil }
        let isEmptyItem = content.substring(from: m.indent + m.length).trimmingCharacters(in: .whitespaces).isEmpty
        if isEmptyItem, selection.length == 0 { return TextEdit(range: line, replacement: "") }
        let sign: String
        switch m.kind {
        case .bullet: sign = content.substring(with: NSRange(location: m.indent, length: m.length))
        case .number: sign = "\(m.number + 1). "
        case .todo: sign = "☐ "
        }
        return TextEdit(range: selection, replacement: "\n" + content.substring(to: m.indent) + sign)
    }

    /// Turns the selected lines into a list of `kind`, or back into plain lines when they all are one already.
    /// Only the markers are replaced, so the formatting of the words stays. Edits come last line first and can be
    /// applied in that order.
    public static func toggle(_ kind: ListKind, in text: String, selection: NSRange) -> [TextEdit] {
        let ns = text as NSString
        var lines: [NSRange] = []
        var at = min(selection.location, ns.length)
        let end = min(selection.location + selection.length, ns.length)
        repeat {
            let r = line(in: ns, at: at)
            lines.append(r)
            var next = 0
            ns.getLineStart(nil, end: &next, contentsEnd: nil, for: NSRange(location: at, length: 0))
            if next <= at { break }
            at = next
        } while at < end
        let markers = lines.map { marker(in: ns.substring(with: $0) as NSString) }
        // Empty lines inside a longer selection stay empty.
        let filled = zip(lines, markers).filter { lines.count == 1 || $0.0.length > 0 }
        let remove = !filled.isEmpty && filled.allSatisfy { $0.1?.kind == kind }
        var number = 0
        var edits: [TextEdit] = []
        for (r, m) in filled {
            number += 1
            let old = m.map { NSRange(location: r.location + $0.indent, length: $0.length) }
                ?? NSRange(location: r.location + leadingSpaces(ns.substring(with: r) as NSString), length: 0)
            let sign: String
            switch kind {
            case .bullet: sign = "• "
            case .number: sign = "\(number). "
            case .todo: sign = "☐ "
            }
            edits.append(TextEdit(range: old, replacement: remove ? "" : sign))
        }
        return edits.reversed()
    }

    private static func leadingSpaces(_ line: NSString) -> Int {
        var i = 0
        while i < line.length, line.character(at: i) == 32 || line.character(at: i) == 9 { i += 1 }
        return i
    }

    /// Where the selection ends up after `edits` (last line first, as `toggle` returns them).
    public static func selection(_ selection: NSRange, after edits: [TextEdit]) -> NSRange {
        func moved(_ p: Int) -> Int {
            var out = p
            for e in edits {
                let delta = (e.replacement as NSString).length - e.range.length
                if e.range.location + e.range.length <= p { out += delta } else if e.range.location < p { out = min(out, e.range.location) }
            }
            return max(0, out)
        }
        let start = moved(selection.location), end = moved(selection.location + selection.length)
        return NSRange(location: start, length: max(0, end - start))
    }

    /// A tap on "☐" or "☑" at `location` ticks it on or off. nil when there is no checkbox there.
    public static func checkboxTapped(_ text: String, at location: Int) -> TextEdit? {
        let ns = text as NSString
        guard location >= 0, location < ns.length else { return nil }
        let r = line(in: ns, at: location)
        guard let m = marker(in: ns.substring(with: r) as NSString), m.kind == .todo, location == r.location + m.indent else { return nil }
        return TextEdit(range: NSRange(location: location, length: 1), replacement: m.isDone ? "☐" : "☑")
    }

    /// A line without its bullet or checkbox, for search results and the assistant (numbers stay: they carry meaning).
    static func withoutSign(_ line: String) -> String {
        let ns = line as NSString
        guard let m = marker(in: ns), m.kind != .number else { return line }
        return ns.substring(from: m.indent + m.length)
    }
}

extension ListEditing {
    /// Indent and marker of a list line ("  • "), nil for other lines. The app measures it for the hanging indent.
    public static func sign(of line: String) -> String? {
        let ns = line as NSString
        return marker(in: ns).map { ns.substring(to: $0.indent + $0.length) }
    }
}
