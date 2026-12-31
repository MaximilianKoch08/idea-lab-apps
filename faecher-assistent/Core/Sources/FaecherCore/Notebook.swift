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

/// A picture on a page: a photo of the board, a screenshot, a scan. The file is `<id>.jpg` next to the strokes.
public struct PagePicture: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Where it lies, in page points, as it is seen (after turning).
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Quarter turns to the right, 0 to 3.
    public var turns: Int
    /// What can be read in it. nil: not read yet.
    public var text: String?

    public init(id: UUID = UUID(), x: Double, y: Double, width: Double, height: Double, turns: Int = 0, text: String? = nil) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.turns = turns
        self.text = text
    }

    /// A new picture on a page: as big as it may be, in the middle of what is visible, all of it on the paper.
    public static func placed(pixelWidth: Double, pixelHeight: Double, on page: NotebookPage, around y: Double, share: Double = 0.6) -> PagePicture {
        let ratio = max(pixelHeight, 1) / max(pixelWidth, 1)
        var w = page.width * share, h = w * ratio
        let most = page.height * min(share + 0.1, 1)
        if h > most { h = most; w = h / ratio }
        let top = min(max(y - h / 2, 12), max(page.height - h - 12, 0))
        return PagePicture(x: (page.width - w) / 2, y: top, width: w, height: h)
    }

    /// Scaled with its proportions around its top left corner, never tiny and never wider than the page.
    public mutating func resize(toWidth w: Double, page: NotebookPage) {
        let ratio = height / max(width, 1)
        width = min(max(w, 40), page.width)
        height = width * ratio
    }

    /// Never completely off the paper: 24 points stay to grab.
    public mutating func move(dx: Double, dy: Double, page: NotebookPage) {
        x = min(max(x + dx, 24 - width), page.width - 24)
        y = min(max(y + dy, 24 - height), page.height - 24)
    }

    /// A quarter turn to the right around its middle.
    public mutating func turn() {
        turns = (turns + 1) % 4
        let cx = x + width / 2, cy = y + height / 2
        swap(&width, &height)
        x = cx - width / 2
        y = cy - height / 2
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
    /// Under the strokes, the first one lowest.
    public var pictures: [PagePicture]
    /// What was recognised in the handwriting, one line each.
    public var handwriting: String
    /// Other ways the handwriting could be read. Only the search looks here, no answer is built on them.
    public var guesses: String
    /// The text of the PDF page underneath.
    public var pdfText: String
    /// Strokes changed (or a PDF page came in) since the page was last read.
    public var needsReading: Bool
    /// The strong model still has to read the handwriting. Only a reading that worked takes this away.
    public var wantsBetterReading = false

    public init(id: UUID = UUID(), paper: PaperStyle = .grid, width: Double = NotebookPage.a4.width,
                height: Double = NotebookPage.a4.height, pdfPage: Int? = nil, texts: [PageText] = [], pictures: [PagePicture] = [],
                handwriting: String = "", guesses: String = "", pdfText: String = "", needsReading: Bool = false) {
        self.guesses = guesses
        self.id = id
        self.paper = paper
        self.width = width
        self.height = height
        self.pdfPage = pdfPage
        self.texts = texts
        self.pictures = pictures
        self.handwriting = handwriting
        self.pdfText = pdfText
        self.needsReading = needsReading
    }

    enum CodingKeys: String, CodingKey { case id, paper, width, height, pdfPage, texts, pictures, handwriting, guesses, pdfText, needsReading, wantsBetterReading }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), paper: try c.decode(PaperStyle.self, forKey: .paper),
                  width: try c.decode(Double.self, forKey: .width), height: try c.decode(Double.self, forKey: .height),
                  pdfPage: try c.decodeIfPresent(Int.self, forKey: .pdfPage), texts: try c.decodeIfPresent([PageText].self, forKey: .texts) ?? [],
                  // Since version 5.
                  pictures: try c.decodeIfPresent([PagePicture].self, forKey: .pictures) ?? [],
                  handwriting: try c.decodeIfPresent(String.self, forKey: .handwriting) ?? "",
                  // Since version 7.
                  guesses: try c.decodeIfPresent(String.self, forKey: .guesses) ?? "",
                  pdfText: try c.decodeIfPresent(String.self, forKey: .pdfText) ?? "",
                  needsReading: try c.decodeIfPresent(Bool.self, forKey: .needsReading) ?? true)
        wantsBetterReading = try c.decodeIfPresent(Bool.self, forKey: .wantsBetterReading) ?? false
    }

    /// Typed text from top to bottom, what is in the pictures, then the handwriting. Taken as written: no line is dropped here, a lone
    /// "1789" or "Aufgabe 2" on every page is what the student wrote.
    var writtenLines: [String] {
        let typed = texts.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map(\.text)
        let seen = pictures.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.compactMap(\.text)
        return (typed + seen + [handwriting]).flatMap(NotebookPage.lines)
    }

    static func lines(_ s: String) -> [String] {
        s.components(separatedBy: .newlines).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
    }

    /// Nothing written, typed or printed on it as far as this file knows (strokes that say nothing readable count
    /// as `needsReading` until they were read).
    public var looksEmpty: Bool { texts.isEmpty && pictures.isEmpty && handwriting.isEmpty && pdfPage == nil && !needsReading }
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

    /// Moves a page up or down, never past the ends.
    public mutating func movePage(_ id: UUID, by steps: Int) {
        guard let i = index(of: id) else { return }
        let to = min(max(i + steps, 0), pages.count - 1)
        pages.insert(pages.remove(at: i), at: to)
    }

    /// Copies a page with its typed text and pictures. The caller copies the strokes and picture files to the new
    /// ids (pictures keep their order).
    public mutating func duplicatePage(_ id: UUID) -> NotebookPage? {
        guard let i = index(of: id) else { return nil }
        var copy = pages[i]
        copy.id = UUID()
        copy.texts = copy.texts.map { t in var c = t; c.id = UUID(); return c }
        copy.pictures = copy.pictures.map { p in var c = p; c.id = UUID(); return c }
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
    public mutating func setReading(_ id: UUID, handwriting: String, guesses: String = "", pdfText: String?, pictures: [UUID: String] = [:], stillCurrent: Bool = true) -> Bool {
        guard let i = index(of: id), stillCurrent else { return false }
        pages[i].handwriting = NotebookPage.lines(handwriting).joined(separator: "\n")
        pages[i].guesses = NotebookPage.lines(guesses).joined(separator: "\n")
        if let pdfText { pages[i].pdfText = pdfText }
        for k in pages[i].pictures.indices { if let t = pictures[pages[i].pictures[k].id] { pages[i].pictures[k].text = t } }
        pages[i].needsReading = false
        return true
    }

    /// What the strong model read takes the place of what the device read, which stays for the search.
    public mutating func setBetterReading(_ id: UUID, _ text: String) {
        guard let i = index(of: id) else { return }
        pages[i].guesses = NotebookPage.lines(pages[i].handwriting + "\n" + pages[i].guesses).joined(separator: "\n")
        pages[i].handwriting = NotebookPage.lines(text).joined(separator: "\n")
        pages[i].wantsBetterReading = false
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
    /// Has a folder of its own: strokes, pictures, a PDF or the stored original.
    public var hasFiles: Bool { isNotebook || source == .file }
}
