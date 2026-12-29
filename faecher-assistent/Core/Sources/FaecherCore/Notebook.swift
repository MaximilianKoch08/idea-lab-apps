import Foundation

/// What a notebook page looks like before anything is written on it.
public enum PaperStyle: String, Codable, CaseIterable, Sendable {
    case grid, ruled, dots, blank

    public var label: String {
        switch self {
        case .grid: return "Kariert"
        case .ruled: return "Liniert"
        case .dots: return "Gepunktet"
        case .blank: return "Blanko"
        }
    }

    public init(from decoder: Decoder) throws {
        self = PaperStyle(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .blank
    }
}

/// Typed text placed on a page. Position and size in page points, origin top left.
public struct PageText: Codable, Hashable, Identifiable, Sendable {
    public static let sizes: [Double] = [12, 15, 19, 25]
    public static let colorCount = 4

    public var id: UUID
    public var x: Double
    public var y: Double
    public var text: String
    public var size: Double
    public var bold: Bool
    /// 0 ink, 1 blue, 2 red, 3 green.
    public var color: Int

    public init(id: UUID = UUID(), x: Double, y: Double, text: String = "", size: Double = 15, bold: Bool = false, color: Int = 0) {
        self.id = id
        self.x = x
        self.y = y
        self.text = text
        self.size = size
        self.bold = bold
        self.color = color
    }

    /// The next larger or smaller size of the fixed steps; stays at the ends.
    public mutating func step(by delta: Int) {
        let i = PageText.sizes.enumerated().min { abs($0.element - size) < abs($1.element - size) }?.offset ?? 1
        size = PageText.sizes[min(max(i + delta, 0), PageText.sizes.count - 1)]
    }
}

/// One page. The strokes themselves are too big for the app's JSON file: the app keeps them as one file per page
/// (named after `id`); here is only what the search, the citations and the page list need.
public struct NotebookPage: Codable, Hashable, Identifiable, Sendable {
    /// A4 in points.
    public static let a4 = (width: 595.0, height: 842.0)

    public var id: UUID
    public var paper: PaperStyle
    public var width: Double
    public var height: Double
    /// Index of the page in the notebook's PDF, nil for plain paper.
    public var pdfPage: Int?
    public var texts: [PageText]
    /// What was recognised in the handwriting, one line each.
    public var handwriting: String
    /// The text of the PDF page underneath.
    public var pdfText: String
    /// Strokes changed (or a PDF page came in) since the page was last read.
    public var needsReading: Bool

    public init(id: UUID = UUID(), paper: PaperStyle = .grid, width: Double = NotebookPage.a4.width,
                height: Double = NotebookPage.a4.height, pdfPage: Int? = nil, texts: [PageText] = [],
                handwriting: String = "", pdfText: String = "", needsReading: Bool = false) {
        self.id = id
        self.paper = paper
        self.width = width
        self.height = height
        self.pdfPage = pdfPage
        self.texts = texts
        self.handwriting = handwriting
        self.pdfText = pdfText
        self.needsReading = needsReading
    }

    /// Typed text from top to bottom, then the handwriting. Taken as written: no line is dropped here, a lone
    /// "1789" or "Aufgabe 2" on every page is what the student wrote.
    var writtenLines: [String] {
        let typed = texts.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map(\.text)
        return (typed + [handwriting]).flatMap(NotebookPage.lines)
    }

    static func lines(_ s: String) -> [String] {
        s.components(separatedBy: .newlines).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
    }

    /// Nothing written, typed or printed on it as far as this file knows (strokes that say nothing readable count
    /// as `needsReading` until they were read).
    public var looksEmpty: Bool { texts.isEmpty && handwriting.isEmpty && pdfPage == nil && !needsReading }
}

public struct Notebook: Codable, Hashable, Sendable {
    /// Never empty in a notebook made here; `removePage` keeps the last page.
    public var pages: [NotebookPage]

    public init(pages: [NotebookPage] = [NotebookPage()]) {
        self.pages = pages.isEmpty ? [NotebookPage()] : pages
    }

    public func index(of id: UUID) -> Int? { pages.firstIndex { $0.id == id } }

    /// A new page after `index`, with the paper of that page. PDF pages are followed by paper of the same size.
    @discardableResult
    public mutating func addPage(after index: Int, paper: PaperStyle? = nil) -> NotebookPage {
        let before = pages.indices.contains(index) ? pages[index] : pages.last
        let page = NotebookPage(paper: paper ?? before?.paper ?? .grid, width: before?.width ?? NotebookPage.a4.width,
                                height: before?.height ?? NotebookPage.a4.height)
        pages.insert(page, at: min(max(index + 1, 0), pages.count))
        return page
    }

    /// Copies a page with its typed text. The caller copies the strokes to the new id.
    public mutating func duplicatePage(_ id: UUID) -> NotebookPage? {
        guard let i = index(of: id) else { return nil }
        var copy = pages[i]
        copy.id = UUID()
        copy.texts = copy.texts.map { t in var c = t; c.id = UUID(); return c }
        pages.insert(copy, at: i + 1)
        return copy
    }

    /// False (and nothing changes) for the last remaining page or an unknown id.
    @discardableResult
    public mutating func removePage(_ id: UUID) -> Bool {
        guard pages.count > 1, let i = index(of: id) else { return false }
        pages.remove(at: i)
        return true
    }

    /// Puts what was read into the page. False when the page is gone or was written on again meanwhile
    /// (`stillCurrent` is false): then the reading is stale and the page stays marked.
    @discardableResult
    public mutating func setReading(_ id: UUID, handwriting: String, pdfText: String?, stillCurrent: Bool = true) -> Bool {
        guard let i = index(of: id), stillCurrent else { return false }
        pages[i].handwriting = NotebookPage.lines(handwriting).joined(separator: "\n")
        if let pdfText { pages[i].pdfText = pdfText }
        pages[i].needsReading = false
        return true
    }

    public var pagesToRead: [NotebookPage] { pages.filter(\.needsReading) }
}

extension Note {
    /// A notebook's `body` is what can be read on its pages, with a page map, so the search and the assistant treat
    /// it like any other note and can cite "Heft Analysis, S. 4". Call after every change to `notebook`.
    public mutating func syncNotebookText() {
        guard let notebook else { return }
        // Page numbers and repeated headers are only taken out of the PDF's own text.
        let printed = TextCleanup.clean(pages: notebook.pages.map(\.pdfText))
        let printedLines = printed.text.isEmpty ? [] : printed.text.components(separatedBy: "\n")
        var all: [String] = [], starts: [Int] = []
        for (i, page) in notebook.pages.enumerated() {
            starts.append(all.count)
            let from = printed.pageStarts[i], to = i + 1 < printed.pageStarts.count ? printed.pageStarts[i + 1] : printedLines.count
            all += printedLines[from..<max(from, to)] + page.writtenLines
        }
        body = all.joined(separator: "\n")
        pageStarts = starts
        pageCount = notebook.pages.count
    }

    public static func notebook(subjectID: UUID, title: String, paper: PaperStyle, at date: Date) -> Note {
        var n = Note(subjectID: subjectID, title: title, body: "", addedAt: date, source: .notebook)
        n.notebook = Notebook(pages: [NotebookPage(paper: paper)])
        n.syncNotebookText()
        return n
    }

    /// The lines of `body` that come from one page: exactly what the search and the assistant see of it.
    public func text(ofPage index: Int) -> String {
        guard let starts = pageStarts, starts.indices.contains(index), !body.isEmpty else { return "" }
        let lines = body.components(separatedBy: "\n"), end = index + 1 < starts.count ? starts[index + 1] : lines.count
        return starts[index] < end ? lines[starts[index]..<min(end, lines.count)].joined(separator: "\n") : ""
    }

    public var isNotebook: Bool { notebook != nil }
}
