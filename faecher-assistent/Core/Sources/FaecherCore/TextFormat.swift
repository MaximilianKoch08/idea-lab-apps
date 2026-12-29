import Foundation

/// How a stretch of a typed note looks. The words stay in `Note.body` as plain text (that is what the search and the
/// assistant read); lists are plain characters too ("• ", "1. ", "☐ "), see `ListEditing`.
public enum TextStyle: String, Codable, CaseIterable, Sendable {
    case title, heading, bold, italic, underline, strike, highlight

    /// Applies to whole lines, and a line has at most one of them.
    public var isLineStyle: Bool { self == .title || self == .heading }
}

/// A set of styles as one number, so an attributed string can carry it as a single attribute.
public struct TextStyles: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public init(_ style: TextStyle) { self.init(rawValue: 1 << TextStyle.allCases.firstIndex(of: style)!) }

    public var list: [TextStyle] { TextStyle.allCases.filter { contains(TextStyles($0)) } }
    public static let lineStyles: TextStyles = [TextStyles(.title), TextStyles(.heading)]
}

/// Position and length count UTF-16 units, like `NSRange`.
public struct TextSpan: Codable, Hashable, Sendable {
    public var style: TextStyle
    public var start: Int
    public var length: Int

    public init(_ style: TextStyle, start: Int, length: Int) {
        self.style = style
        self.start = start
        self.length = length
    }
}

public struct TextFormat: Codable, Hashable, Sendable {
    public private(set) var spans: [TextSpan]

    public init(spans: [TextSpan] = [], length: Int? = nil) {
        self.spans = TextFormat.normalized(spans, length: length)
    }

    /// From runs of an attributed string.
    public init(runs: [(range: NSRange, styles: TextStyles)]) {
        self.init(spans: runs.flatMap { r in r.styles.list.map { TextSpan($0, start: r.range.location, length: r.range.length) } })
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spans = TextFormat.normalized(try c.decode([Lossy<TextSpan>].self, forKey: .spans).compactMap(\.value), length: nil)
    }

    enum CodingKeys: String, CodingKey { case spans }

    public var isEmpty: Bool { spans.isEmpty }

    /// Sorted, touching spans of one style joined, everything outside the text cut off.
    static func normalized(_ spans: [TextSpan], length: Int?) -> [TextSpan] {
        var out: [TextSpan] = []
        for style in TextStyle.allCases {
            var last: TextSpan?
            for s in spans.filter({ $0.style == style }).sorted(by: { $0.start < $1.start }) {
                let start = max(0, s.start), end = min(s.start + s.length, length ?? Int.max)
                guard end > start else { continue }
                if let l = last, start <= l.start + l.length {
                    last!.length = max(l.start + l.length, end) - l.start
                } else {
                    if let l = last { out.append(l) }
                    last = TextSpan(style, start: start, length: end - start)
                }
            }
            if let last { out.append(last) }
        }
        return out
    }

    /// The text cut into runs with the same styles, without gaps, for building an attributed string.
    public func runs(length: Int) -> [(range: NSRange, styles: TextStyles)] {
        guard length > 0 else { return [] }
        var cuts: Set<Int> = [0, length]
        for s in spans { cuts.insert(min(max(s.start, 0), length)); cuts.insert(min(s.start + s.length, length)) }
        let sorted = cuts.sorted()
        return zip(sorted, sorted.dropFirst()).map { a, b in
            var styles: TextStyles = []
            for s in spans where s.start <= a && s.start + s.length >= b { styles.insert(TextStyles(s.style)) }
            return (NSRange(location: a, length: b - a), styles)
        }
    }
}
