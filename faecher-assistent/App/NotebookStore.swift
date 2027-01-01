import Foundation
import PDFKit
import PencilKit
import ImageIO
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

    /// The same Word file as pages to write on. The original stays, but the assistant reads only the new one.
    func addPages(from id: UUID, at url: URL) async -> Note? {
        guard let pdf = await OfficePDF.make(from: url), let n = note(id), let made = addNotebook(subject: n.subjectID, pdf: pdf, title: n.title) else { return nil }
        if n.isReadByAssistant { setReadByAssistant(id, false) } else { setReadByAssistant(made.id, false) }
        return note(made.id)
    }

    /// A PDF to write on: every page of it becomes a page of a new notebook. nil when it is not a readable PDF or
    /// can't be stored.
    func addNotebook(subject: UUID, pdf raw: Data, title: String, source: NoteSource = .notebook, course: Int? = nil) -> Note? {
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
        var n = Note(subjectID: subject, title: title, body: "", addedAt: now, source: source)
        n.moodleCourse = course
        n.notebook = Notebook(pages: pages)
        n.syncNotebookText()
        do { try ink.setPDF(raw, document: doc, note: n.id, persist: canPersist) } catch { return nil }
        upsert(n)
        readPendingPages()
        return n
    }

    /// Every change to a notebook goes through here. Its searchable text follows with the next save
    /// (`syncNotebookTexts`): putting 100 pages together on every key would make typing slow.
    func editNotebook(_ id: UUID, byStudent: Bool = true, _ change: (inout Notebook) -> Void) {
        guard !isReadOnly, let i = data.notes.firstIndex(where: { $0.id == id }), var book = data.notes[i].notebook else { return }
        change(&book)
        guard book != data.notes[i].notebook else { return }
        data.notes[i].notebook = book
        if byStudent { data.notes[i].editedAt = now }
        textsBehind.insert(id)
        dataChanged = true
        saveSoon()
    }

    /// Brings `body` and the page map of changed notebooks up to date: before saving, searching and showing them.
    func syncNotebookTexts() {
        for id in textsBehind {
            if let i = data.notes.firstIndex(where: { $0.id == id }) { data.notes[i].syncNotebookText() }
        }
        textsBehind = []
    }

    func inkChanged(_ drawing: PKDrawing, page: UUID, note: UUID) {
        // A page that was just deleted reports its strokes once more: it must not get its file back.
        guard !isReadOnly, let i = self.note(note)?.notebook?.index(of: page) else { return }
        ink.set(drawing, page: page, note: note)
        editNotebook(note) {
            $0.pages[i].needsReading = true
            if cloud.readsHandwriting { $0.pages[i].wantsBetterReading = true }
        }
        saveSoon()
        // Read in the first pause, not only when the page is left: the search should find what was just written.
        idleReading?.cancel()
        idleReading = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            // Something else is being read: this page waits for its turn.
            while self?.readingTask != nil, !Task.isCancelled { try? await Task.sleep(for: .seconds(2)) }
            if !Task.isCancelled { self?.readPendingPages(inPause: true) }
        }
    }

    /// Pages of these files that still have to be read.
    func pagesToRead(in ids: [UUID]) -> Int {
        guard readingTask != nil else { return 0 }
        return data.notes.reduce(0) { $0 + (ids.contains($1.id) ? $1.notebook?.pagesToRead.count ?? 0 : 0) }
    }

    /// Nothing at all on the page, not even an unreadable sketch.
    func isEmpty(_ page: NotebookPage, note: UUID) -> Bool {
        guard page.looksEmpty, case let .drawing(d) = ink.load(page: page.id, note: note) else { return false }
        return d.strokes.isEmpty
    }

    func duplicatePage(_ page: UUID, note: UUID) -> UUID? {
        guard case let .drawing(d) = ink.load(page: page, note: note) else { return nil }
        var copy: NotebookPage?
        editNotebook(note) { copy = $0.duplicatePage(page) }
        guard let copy else { return nil }
        ink.set(d, page: copy.id, note: note)
        // Same order in both, only the ids are new.
        for (old, new) in zip(self.note(note)?.notebook?.pages.first { $0.id == page }?.pictures ?? [], copy.pictures) {
            if let data = ink.source(InkStore.pictureName(old.id), note: note)?.data {
                try? ink.setFile(data, name: InkStore.pictureName(new.id), note: note, persist: canPersist)
            }
        }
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

    // MARK: Pictures on pages

    /// Stores a photo for a page, brought to a sensible size. nil: no picture, or no room.
    func storePicture(_ data: Data, note: UUID) async -> (id: UUID, size: CGSize)? {
        let made: (Data, CGSize)? = await Task.detached(priority: .userInitiated) {
            guard let image = TextRecognizer.downsampled(data), let jpg = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { return nil }
            return (jpg, CGSize(width: image.width, height: image.height))
        }.value
        guard let made, !isReadOnly else { return nil }
        let id = UUID()
        do { try ink.setFile(made.0, name: InkStore.pictureName(id), note: note, persist: canPersist) } catch { return nil }
        return (id, made.1)
    }

    func setPictures(_ pictures: [PagePicture], page: UUID, note: UUID) {
        ink.touch(page)
        editNotebook(note) { b in
            guard let i = b.index(of: page) else { return }
            b.pages[i].pictures = pictures
            if pictures.contains(where: { $0.text == nil }) { b.pages[i].needsReading = true }
        }
    }

    /// Files of pictures nobody uses any more, once the notebook without them is safely stored.
    func removeUnusedPictures(of note: UUID) {
        guard isSaved, let book = self.note(note)?.notebook else { return }
        ink.removePictures(of: note, except: Set(book.pages.flatMap(\.pictures).map(\.id)), persist: canPersist)
    }

    /// Reads pages whose strokes changed, one after the other, on the device. Called when a page is left, a notebook
    /// is closed and on app start; a page written on meanwhile stays marked for the next round.
    /// `inPause`: while somebody writes. Then nothing is sent to a strong model, or every pause would cost something.
    func readPendingPages(inPause: Bool = false) {
        guard isLoaded, !isReadOnly else { return }
        if !inPause { asksStrongReader = true }
        guard readingTask == nil else { return }
        readingTask = Task { @MainActor in
            await readOnDevice()
            if asksStrongReader { asksStrongReader = false; await readStrongly() }
            readingTask = nil
        }
    }

    /// The strong model reads handwriting after the device did, so there is always something to search. A page stays marked
    /// until that worked: without a connection it is tried again the next time.
    private func readStrongly() async {
        var tried = Set<UUID>()
        while cloud.readsHandwriting, let strong = strongModel, !cloud.spending.isReadingUsedUp(limit: cloud.limit, now: Date()) {
            func waits(_ p: NotebookPage) -> Bool { p.wantsBetterReading && !p.needsReading && !tried.contains(p.id) }
            guard let n = data.notes.filter({ $0.isReadByAssistant && $0.notebook?.pages.contains(where: waits) == true }).max(by: { $0.lastTouched < $1.lastTouched }),
                  let page = n.notebook?.pages.first(where: waits) else { return }
            tried.insert(page.id)
            let revision = ink.revision(page.id)
            guard case let .drawing(d) = ink.load(page: page.id, note: n.id) else { continue }
            guard let jpeg = await InkReader.image(d, size: CGSize(width: page.width, height: page.height), scale: 2).flatMap({ UIImage(cgImage: $0).jpegData(compressionQuality: 0.7) }) else {
                editNotebook(n.id, byStudent: false) { b in if let i = b.index(of: page.id) { b.pages[i].wantsBetterReading = false } }
                continue
            }
            var cost = 0.0
            let result: Result<String, any Error>
            do { result = .success(try await CloudReader.read(PageImage(jpeg: jpeg), model: strong.model, key: strong.key, transport: NetworkTransport()) { cost = $0 }) }
            catch { result = .failure(error) }
            spent(cost, reading: true)
            do {
                let text = try result.get()
                guard ink.revision(page.id) == revision else { continue }
                editNotebook(n.id, byStudent: false) { $0.setBetterReading(page.id, text) }
                syncNotebookTexts()
            } catch let p as CloudProblem where [.wrongKey, .noCredit, .busy, .offline].contains(p) {
                return
            } catch {
                // It can't be read, and asking again would only cost again. The device's reading stays.
                editNotebook(n.id, byStudent: false) { b in if let i = b.index(of: page.id) { b.pages[i].wantsBetterReading = false } }
            }
        }
    }

    private func readOnDevice() async {
        var tried = Set<UUID>()
        var reader: (note: UUID, pdf: PDFReader)?
        while let (note, page) = nextToRead(except: tried) {
            tried.insert(page.id)
            guard case let .drawing(d) = ink.load(page: page.id, note: note) else { continue }
            let revision = ink.revision(page.id)
            let size = CGSize(width: page.width, height: page.height)
            let (handwriting, guesses) = await InkReader.read(d, size: size)
            var pdfText: String?
            if let index = page.pdfPage, page.pdfText.isEmpty {
                if reader?.note != note { reader = ink.pdfData(note: note).map { (note, PDFReader(data: $0)) } }
                if let pdf = reader?.pdf { pdfText = await pdf.text(ofPage: index) }
            }
            var pictures: [UUID: String] = [:]
            for p in page.pictures where p.text == nil {
                if let image = await ink.picture(p.id, note: note, maxPixel: 2400)?.cgImage {
                    pictures[p.id] = await TextRecognizer.recognize(image, orientation: p.orientation)
                }
            }
            let current = ink.revision(page.id) == revision
            editNotebook(note, byStudent: false) { $0.setReading(page.id, handwriting: handwriting, guesses: guesses, pdfText: pdfText, pictures: pictures, stillCurrent: current) }
            // An open search sees it at once. Not for every page of a long PDF.
            if !d.strokes.isEmpty { syncNotebookTexts() }
        }
    }

    /// Waits until the pages are read, but not longer than `limit`: a long scanned PDF goes on in the background.
    func finishReading(atMost limit: Duration) async {
        readPendingPages()
        let clock = ContinuousClock(), end = clock.now + limit
        while readingTask != nil, clock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
        syncNotebookTexts()
    }

    private func nextToRead(except tried: Set<UUID>) -> (note: UUID, page: NotebookPage)? {
        // What was written last comes first: a long script must not keep it waiting.
        let waiting = data.notes.filter { $0.notebook?.pages.contains { $0.needsReading && !tried.contains($0.id) } == true }
        guard let n = waiting.max(by: { $0.lastTouched < $1.lastTouched }) else { return nil }
        let pages = n.notebook!.pagesToRead.filter { !tried.contains($0.id) }
        return (pages.first { $0.pdfPage == nil || !$0.pdfText.isEmpty } ?? pages.first).map { (n.id, $0) }
    }

    /// The example notebook's strokes, in memory only.
    func installSampleInk() {
        guard let n = data.notes.first(where: { $0.isNotebook }), let first = n.notebook?.pages.first else { return }
        ink.set(SampleInk.drawing, page: first.id, note: n.id)
    }
}

private extension PagePicture {
    /// How the stored picture lies when it is turned on the page.
    var orientation: CGImagePropertyOrientation { [.up, .right, .down, .left][turns % 4] }
}

/// The text of a PDF's pages, read away from the main thread with its own copy of the document, so the pen never
/// waits for it. Scanned pages go through Apple's Vision.
actor PDFReader {
    private let document: PDFDocument?
    init(data: Data) { document = PDFDocument(data: data) }

    func text(ofPage index: Int) async -> String {
        guard let page = document?.page(at: index) else { return "" }
        let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        guard let picture = TextRecognizer.render(page) else { return "" }
        return await TextRecognizer.recognize(picture)
    }
}

/// Handwriting to text with Apple's Vision, on the device. (iPadOS 27 has a real reader, `PKStrokeRecognizer`: use it as
/// soon as the build machine has Xcode 27.)
enum InkReader {
    static func read(_ drawing: PKDrawing, size: CGSize) async -> (best: String, guesses: String) {
        guard let image = await image(drawing, size: size, scale: 2.5) else { return ("", "") }
        return await TextRecognizer.readings(image)
    }

    static func image(_ drawing: PKDrawing, size: CGSize, scale: CGFloat) async -> CGImage? {
        // Highlighter strokes lie over the words and only confuse the reading.
        let written = PKDrawing(strokes: drawing.strokes.filter { $0.ink.inkType != .marker })
        guard !written.strokes.isEmpty else { return nil }
        return await InkPictures.make {
            let area = CGRect(origin: .zero, size: size).union(written.bounds.insetBy(dx: -8, dy: -8))
            var out: CGImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                let ink = written.image(from: area, scale: scale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let px = CGSize(width: area.width * scale, height: area.height * scale)
                out = UIGraphicsImageRenderer(size: px, format: format).image { c in
                    UIColor.white.setFill()
                    c.fill(CGRect(origin: .zero, size: px))
                    ink.draw(in: CGRect(origin: .zero, size: px))
                }.cgImage
            }
            return out
        }
    }
}

enum SampleInk {
    /// A box drawn exactly around the printed title of the self-test's worksheet, and a line under "Aufgabe 1".
    static var worksheetAnswer: PKDrawing {
        func line(_ p: [(CGFloat, CGFloat)]) -> PKStroke {
            let points = p.enumerated().map { i, q in
                PKStrokePoint(location: CGPoint(x: q.0, y: q.1), timeOffset: Double(i) * 0.05, size: CGSize(width: 2.6, height: 2.6), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.monoline, color: UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1)), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        let box: [(CGFloat, CGFloat)] = [(56, 58), (300, 58), (300, 86), (56, 86), (56, 58)]
        return PKDrawing(strokes: zip(box, box.dropFirst()).map { a, b in line([a, a, b, b]) } + [line([(60, 126), (60, 126), (110, 126), (110, 126)])])
    }

    static var drawing: PKDrawing {
        let colors: [UIColor] = [UIColor(red: 0.10, green: 0.10, blue: 0.16, alpha: 1), UIColor(red: 0.13, green: 0.31, blue: 0.70, alpha: 1),
                                 UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1), UIColor(red: 1, green: 0.87, blue: 0.2, alpha: 1)]
        let strokes = SampleInkData.strokes.map { s -> PKStroke in
            // PencilKit draws a point size below about 2 as nothing at all.
            let width = s[1] == 1 ? CGFloat(s[2]) / 10 : 1.9 + CGFloat(s[2]) / 20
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
