import Foundation
import PDFKit
import PencilKit
import UIKit
import FaecherCore

/// Notebooks: pages, strokes, and reading the handwriting so the assistant can use it.
extension Store {
    func note(_ id: UUID) -> Note? { data.notes.first { $0.id == id } }

    func addNotebook(subject: UUID, paper: PaperStyle) -> Note {
        let c = Calendar.current.dateComponents([.day, .month], from: now)
        let n = Note.notebook(subjectID: subject, title: "Heft vom \(c.day ?? 0).\(c.month ?? 0).", paper: paper, at: now)
        upsert(n)
        return n
    }

    /// A PDF to write on: every page of it becomes a page of a new notebook. nil when it is not a readable PDF or
    /// can't be stored.
    func addNotebook(subject: UUID, pdf raw: Data, title: String) -> Note? {
        guard let doc = PDFDocument(data: raw), doc.pageCount > 0, !doc.isLocked else { return nil }
        var pages: [NotebookPage] = []
        for i in 0..<doc.pageCount {
            guard let p = doc.page(at: i) else { continue }
            let box = p.bounds(for: .cropBox)
            let turned = p.rotation % 180 != 0
            var size = turned ? CGSize(width: box.height, height: box.width) : box.size
            guard size.width > 1, size.height > 1 else { continue }
            // Slides and scans come in all sizes: bring them to about A4, so pens and text sizes feel the same.
            let scale = NotebookPage.a4.height / max(size.width, size.height)
            size = CGSize(width: size.width * scale, height: size.height * scale)
            pages.append(NotebookPage(paper: .blank, width: size.width, height: size.height, pdfPage: i, needsReading: true))
        }
        guard !pages.isEmpty else { return nil }
        var n = Note(subjectID: subject, title: title, body: "", addedAt: now, source: .notebook)
        n.notebook = Notebook(pages: pages)
        n.syncNotebookText()
        do { try ink.setPDF(raw, document: doc, note: n.id, persist: canPersist) } catch { return nil }
        upsert(n)
        readPendingPages()
        return n
    }

    /// Every change to a notebook goes through here, so its searchable text and page map always fit.
    func editNotebook(_ id: UUID, _ change: (inout Notebook) -> Void) {
        guard !isReadOnly, let i = data.notes.firstIndex(where: { $0.id == id }), var book = data.notes[i].notebook else { return }
        change(&book)
        guard book != data.notes[i].notebook else { return }
        data.notes[i].notebook = book
        data.notes[i].syncNotebookText()
        saveSoon()
    }

    func inkChanged(_ drawing: PKDrawing, page: UUID, note: UUID) {
        guard !isReadOnly else { return }
        ink.set(drawing, page: page, note: note)
        editNotebook(note) { b in
            if let i = b.index(of: page) { b.pages[i].needsReading = true }
        }
        saveSoon()
    }

    func duplicatePage(_ page: UUID, note: UUID) -> UUID? {
        guard case let .drawing(d) = ink.load(page: page, note: note) else { return nil }
        var copy: NotebookPage?
        editNotebook(note) { copy = $0.duplicatePage(page) }
        guard let copy else { return nil }
        ink.set(d, page: copy.id, note: note)
        saveNow()
        return copy.id
    }

    func removePage(_ page: UUID, note: UUID) {
        var removed = false
        editNotebook(note) { removed = $0.removePage(page) }
        guard removed else { return }
        saveNow()   // first the notebook without the page, then its strokes
        ink.removePage(page, note: note, persist: canPersist)
    }

    /// Reads pages whose strokes changed, one after the other, on the device. Called when a page is left, a notebook
    /// is closed and on app start; a page written on meanwhile stays marked for the next round.
    func readPendingPages() {
        guard readingTask == nil, isLoaded, !isReadOnly else { return }
        readingTask = Task { @MainActor in
            var tried = Set<UUID>()
            while let (note, page) = nextToRead(except: tried) {
                tried.insert(page.id)
                guard case let .drawing(d) = ink.load(page: page.id, note: note) else { continue }
                let revision = ink.revision(page.id)
                let handwriting = await InkReader.read(d, size: CGSize(width: page.width, height: page.height))
                var pdfText: String?
                if let index = page.pdfPage, page.pdfText.isEmpty {
                    pdfText = ink.pdf(note: note)?.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if pdfText == "", let p = ink.pdf(note: note)?.page(at: index), let picture = TextRecognizer.render(p) {
                        pdfText = await TextRecognizer.recognize(picture)
                    }
                }
                let current = ink.revision(page.id) == revision
                editNotebook(note) { $0.setReading(page.id, handwriting: handwriting, pdfText: pdfText, stillCurrent: current) }
            }
            readingTask = nil
        }
    }

    /// Waits until the pages are read, but not longer than `limit`: a long scanned PDF goes on in the background.
    func finishReading(atMost limit: Duration) async {
        readPendingPages()
        let clock = ContinuousClock(), end = clock.now + limit
        while readingTask != nil, clock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
    }

    private func nextToRead(except tried: Set<UUID>) -> (note: UUID, page: NotebookPage)? {
        for n in data.notes {
            if let p = n.notebook?.pagesToRead.first(where: { !tried.contains($0.id) }) { return (n.id, p) }
        }
        return nil
    }

    /// The example notebook's strokes, in memory only.
    func installSampleInk() {
        guard let n = data.notes.first(where: { $0.isNotebook }), let first = n.notebook?.pages.first else { return }
        ink.set(SampleInk.drawing, page: first.id, note: n.id)
    }
}

/// Handwriting to text with Apple's Vision, on the device.
enum InkReader {
    static func read(_ drawing: PKDrawing, size: CGSize) async -> String {
        // Highlighter strokes lie over the words and only confuse the reading.
        let written = PKDrawing(strokes: drawing.strokes.filter { $0.ink.inkType != .marker })
        guard !written.strokes.isEmpty else { return "" }
        let image: CGImage? = await Task.detached(priority: .utility) {
            let area = CGRect(origin: .zero, size: size).union(written.bounds.insetBy(dx: -8, dy: -8))
            var out: CGImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                let ink = written.image(from: area, scale: 2.5)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let px = CGSize(width: area.width * 2.5, height: area.height * 2.5)
                out = UIGraphicsImageRenderer(size: px, format: format).image { c in
                    UIColor.white.setFill()
                    c.fill(CGRect(origin: .zero, size: px))
                    ink.draw(in: CGRect(origin: .zero, size: px))
                }.cgImage
            }
            return out
        }.value
        guard let image else { return "" }
        return await TextRecognizer.recognize(image)
    }
}

enum SampleInk {
    static var drawing: PKDrawing {
        let colors: [UIColor] = [UIColor(red: 0.10, green: 0.10, blue: 0.16, alpha: 1), UIColor(red: 0.13, green: 0.31, blue: 0.70, alpha: 1),
                                 UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1), UIColor(red: 1, green: 0.87, blue: 0.2, alpha: 1)]
        let strokes = SampleInkData.strokes.map { s -> PKStroke in
            // PencilKit draws a point size below about 2 as nothing at all.
            let width = s[1] == 1 ? CGFloat(s[2]) / 10 : 1.9 + CGFloat(s[2]) / 13
            let points = stride(from: 3, to: s.count - 1, by: 2).enumerated().map { i, k in
                PKStrokePoint(location: CGPoint(x: CGFloat(s[k]) / 10, y: CGFloat(s[k + 1]) / 10), timeOffset: Double(i) * 0.02,
                              size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            let path = PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 1_796_900_000))
            return PKStroke(ink: PKInk(s[1] == 1 ? .marker : .monoline, color: colors[s[0]]), path: path)
        }
        return PKDrawing(strokes: strokes)
    }
}
