import Foundation

/// The words in Word and PowerPoint files. Both are zip archives with XML inside; iOS has no reader for them, so this
/// takes out just the text: one page for a Word file, one per slide for PowerPoint. Pictures, tables' layout and
/// formulas are not read.
public enum OfficeText {
    /// `inflate`: raw deflate (RFC 1951), given the size to expect. On the phone Apple's Compression does that.
    public static func pages(_ file: Data, inflate: (Data, Int) -> Data?) -> [String]? {
        guard let zip = Zip(file) else { return nil }
        func xml(_ name: String) -> String? {
            zip.entry(name, inflate: inflate).flatMap { String(data: $0, encoding: .utf8) }
        }
        if let doc = xml("word/document.xml") {
            return [text(doc, run: "w:t", paragraph: "w:p", breaks: ["w:br", "w:cr"], tab: "w:tab")]
        }
        let slides = zip.names.compactMap { n -> Int? in
            guard n.hasPrefix("ppt/slides/slide"), n.hasSuffix(".xml") else { return nil }
            return Int(n.dropFirst("ppt/slides/slide".count).dropLast(4))
        }.sorted()
        guard !slides.isEmpty else { return nil }
        return slides.map { i in xml("ppt/slides/slide\(i).xml").map { text($0, run: "a:t", paragraph: "a:p", breaks: ["a:br"], tab: "") } ?? "" }
    }

    /// Reads the text runs in order; a new line per paragraph.
    static func text(_ xml: String, run: String, paragraph: String, breaks: Set<String>, tab: String) -> String {
        var out = "", inRun = false
        var rest = Substring(xml)
        while let open = rest.firstIndex(of: "<") {
            if inRun { out += unescape(rest[..<open]) }
            guard let close = rest[open...].firstIndex(of: ">") else { break }
            let tag = rest[rest.index(after: open)..<close]
            let name = tag.drop { $0 == "/" }.prefix { !$0.isWhitespace && $0 != "/" }
            let ends = tag.first == "/", empty = tag.last == "/"
            if name == run { inRun = !ends && !empty }
            else if name == paragraph, ends || empty { out += "\n" }
            else if breaks.contains(String(name)), !ends { out += "\n" }
            else if !tab.isEmpty, name == tab, !ends { out += " " }
            rest = rest[rest.index(after: close)...]
        }
        return TextCleanup.cleanLines(out).joined(separator: "\n")
    }

    static func unescape(_ s: Substring) -> String {
        guard s.contains("&") else { return String(s) }
        var out = "", rest = s
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            guard let end = rest[amp...].prefix(12).firstIndex(of: ";") else { out += "&"; rest = rest[rest.index(after: amp)...]; continue }
            let e = rest[rest.index(after: amp)..<end]
            switch e {
            case "amp": out += "&"
            case "lt": out += "<"
            case "gt": out += ">"
            case "quot": out += "\""
            case "apos": out += "'"
            default:
                let code = e.hasPrefix("#x") ? UInt32(e.dropFirst(2), radix: 16) : e.hasPrefix("#") ? UInt32(e.dropFirst()) : nil
                if let u = code.flatMap(Unicode.Scalar.init) { out.unicodeScalars.append(u) } else { out += "&\(e);" }
            }
            rest = rest[rest.index(after: end)...]
        }
        return out + rest
    }
}

/// Just enough of the zip format to read single entries. Every offset is checked: the files come from anywhere.
struct Zip {
    private struct Entry { var method: Int; var packed: Int; var size: Int; var offset: Int }
    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]
    /// Nothing sensible in a school file is bigger, and a tiny file could claim to unpack to gigabytes.
    static let largestEntry = 40_000_000

    var names: [String] { Array(entries.keys) }

    init?(_ data: Data) {
        bytes = [UInt8](data)
        // The directory's end marker is in the last 64 KB.
        guard bytes.count >= 22, let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 65_535), by: -1).first(where: { u32($0) == 0x0605_4b50 }) else { return nil }
        var at = Int(u32(end + 16) ?? 0)
        for _ in 0..<Int(u16(end + 10) ?? 0) {
            guard u32(at) == 0x0201_4b50, let method = u16(at + 10), let packed = u32(at + 20), let size = u32(at + 24),
                  let n = u16(at + 28), let extra = u16(at + 30), let comment = u16(at + 32), let offset = u32(at + 42),
                  at + 46 + Int(n) <= bytes.count else { return nil }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + Int(n))], as: UTF8.self)
            entries[name] = Entry(method: Int(method), packed: Int(packed), size: Int(size), offset: Int(offset))
            at += 46 + Int(n) + Int(extra) + Int(comment)
        }
    }

    private func u16(_ i: Int) -> UInt16? { i >= 0 && i + 2 <= bytes.count ? UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 : nil }
    private func u32(_ i: Int) -> UInt32? {
        guard let a = u16(i), let b = u16(i + 2) else { return nil }
        return UInt32(a) | UInt32(b) << 16
    }

    func entry(_ name: String, inflate: (Data, Int) -> Data?) -> Data? {
        guard let e = entries[name], e.size <= Zip.largestEntry, u32(e.offset) == 0x0403_4b50,
              let n = u16(e.offset + 26), let extra = u16(e.offset + 28) else { return nil }
        let start = e.offset + 30 + Int(n) + Int(extra)
        guard start + e.packed <= bytes.count else { return nil }
        let packed = Data(bytes[start..<(start + e.packed)])
        switch e.method {
        case 0: return packed
        case 8: return inflate(packed, e.size)
        default: return nil
        }
    }
}
