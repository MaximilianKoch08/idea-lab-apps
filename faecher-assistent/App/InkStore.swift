import Foundation
import Observation
import PDFKit
import PencilKit
import UIKit
import FaecherCore

/// The files behind the notes, a folder "Hefte/<note>" for each: the strokes of every page ("<page>.ink"), the PDF
/// somebody writes on ("vorlage.pdf"), pictures on pages ("<picture>.jpg") and stored originals ("original.docx").
/// Kept out of `faecher.json`, which is rewritten on every change. The example lives in memory only.
@MainActor
@Observable
final class InkStore {
    enum Loaded {
        case drawing(PKDrawing)
        /// The file is there but can't be read (phone locked, damaged). It must not be written over.
        case unreadable
    }

    /// Goes up with every change of a page's strokes: page pictures redraw, stale readings are dropped.
    private(set) var revisions: [UUID: Int] = [:]
    @ObservationIgnored private var drawings: [UUID: PKDrawing] = [:]
    @ObservationIgnored private var unsaved: [UUID: UUID] = [:]   // page → note
    /// PDFs that are not on the disk (the example).
    @ObservationIgnored private var documents: [UUID: PDFDocument] = [:]
    /// The last few that were used. Two hundred scripts at once would not fit into the memory.
    @ObservationIgnored private let recent: NSCache<NSUUID, PDFDocument> = { let c = NSCache<NSUUID, PDFDocument>(); c.countLimit = 6; return c }()
    @ObservationIgnored private let printers: NSCache<NSUUID, PDFPrinter> = { let c = NSCache<NSUUID, PDFPrinter>(); c.countLimit = 16; return c }()
    /// Files of the example, "<note>/<name>".
    @ObservationIgnored private var memory: [String: Data] = [:]
    /// Which pages have an ink file, and how big. Read once per notebook.
    @ObservationIgnored private var inkFiles: [UUID: [UUID: Int]] = [:]
    /// PDF pages as pictures. Gives memory back by itself when the system asks for it.
    @ObservationIgnored private let prints: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = UIDevice.current.userInterfaceIdiom == .pad ? 160_000_000 : 80_000_000
        return c
    }()
    /// Pages whose strokes an open canvas holds.
    @ObservationIgnored private var inUse: [ObjectIdentifier: Set<UUID>] = [:]
    @ObservationIgnored private let root: URL?
    @ObservationIgnored let disk = DiskWriter()

    init(root: URL?) {
        self.root = root?.appendingPathComponent("Hefte", isDirectory: true)
    }

    func revision(_ page: UUID) -> Int { revisions[page] ?? 0 }

    private func folder(_ note: UUID) -> URL? { root?.appendingPathComponent(note.uuidString, isDirectory: true) }
    private func file(_ page: UUID, _ note: UUID) -> URL? { folder(note)?.appendingPathComponent(page.uuidString + ".ink") }

    func load(page: UUID, note: UUID) -> Loaded {
        if let d = drawings[page] { return .drawing(d) }
        guard let url = file(page, note), FileManager.default.fileExists(atPath: url.path) else { return .drawing(PKDrawing()) }
        guard let raw = try? Data(contentsOf: url), let d = try? PKDrawing(data: raw) else { return .unreadable }
        drawings[page] = d
        return .drawing(d)
    }

    /// Gets a page's strokes on any thread, without keeping them in memory.
    func strokes(_ page: UUID, note: UUID) -> @Sendable () -> PKDrawing? {
        let ready = drawings[page], url = file(page, note)
        return { ready ?? url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? PKDrawing(data: $0) } }
    }

    /// About how many strokes a page has (0: none), without reading it.
    func weight(page: UUID, note: UUID) -> Int {
        if let d = drawings[page] { return d.strokes.count }
        if inkFiles[note] == nil {
            var sizes: [UUID: Int] = [:]
            for f in folder(note).flatMap({ try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.fileSizeKey]) }) ?? [] where f.pathExtension == "ink" {
                guard let id = UUID(uuidString: f.deletingPathExtension().lastPathComponent) else { continue }
                sizes[id] = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 1
            }
            inkFiles[note] = sizes
        }
        // A written letter takes some 400 bytes.
        return inkFiles[note]?[page].map { max($0 / 400, 1) } ?? 0
    }

    /// A page's strokes as a picture, read and drawn away from the main thread. nil: nothing to see.
    func inkPicture(_ page: NotebookPage, note: UUID, scale: CGFloat) async -> UIImage? {
        guard weight(page: page.id, note: note) > 0 else { return nil }
        let strokes = strokes(page.id, note: note)
        return await InkPictures.make {
            guard let d = strokes(), !d.strokes.isEmpty else { return nil }
            var image: UIImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                image = d.image(from: CGRect(x: 0, y: 0, width: page.width, height: page.height), scale: scale)
            }
            return image
        }
    }

    /// Something on the page besides its strokes changed (a new picture): readings under way are stale, its picture too.
    func touch(_ page: UUID) { revisions[page, default: 0] += 1 }

    /// Keeps the strokes in memory at once; `flush` writes them.
    func set(_ drawing: PKDrawing, page: UUID, note: UUID) {
        drawings[page] = drawing
        unsaved[page] = note
        revisions[page, default: 0] += 1
    }

    /// Writes changed pages. A page that can't be written stays marked and is tried again next time.
    /// `persist` false (example, read-only): nothing touches the disk.
    @discardableResult
    func flush(persist: Bool) -> Bool {
        guard persist else { return true }
        let all = pending(), (done, ok) = InkStore.write(all, disk)
        written(done)
        return ok
    }

    /// One changed page, on its way to the disk.
    struct Pending: Sendable {
        let page: UUID, note: UUID, url: URL, drawing: PKDrawing, revision: Int, turn: Int
    }

    func pending() -> [Pending] {
        let turn = disk.turn()
        return unsaved.compactMap { page, note in
            guard let url = file(page, note), let d = drawings[page] else { return nil }
            return Pending(page: page, note: note, url: url, drawing: d, revision: revision(page), turn: turn)
        }
    }

    /// On any thread. Returns what is safely on the disk, and whether that is everything.
    nonisolated static func write(_ pages: [Pending], _ disk: DiskWriter) -> (done: [Pending], ok: Bool) {
        var done: [Pending] = []
        for p in pages {
            if (try? disk.write(p.drawing.dataRepresentation(), to: p.url, turn: p.turn)) != nil { done.append(p) }
        }
        return (done, done.count == pages.count)
    }

    func written(_ pages: [Pending]) {
        for p in pages where revision(p.page) == p.revision && unsaved[p.page] != nil {
            unsaved[p.page] = nil
            inkFiles[p.note]?[p.page] = p.drawing.strokes.count * 400
        }
    }

    /// Reads strokes ahead, away from the main thread, for a canvas that will need them.
    func preload(_ pages: [UUID], note: UUID) async {
        let missing = pages.filter { drawings[$0] == nil && weight(page: $0, note: note) > 0 }.map { ($0, strokes($0, note: note)) }
        guard !missing.isEmpty else { return }
        let read = await Task.detached(priority: .userInitiated) { missing.map { ($0.0, $0.1()) } }.value
        for (page, d) in read where drawings[page] == nil { drawings[page] = d }
    }

    /// Says which pages an open canvas works with; strokes of all others leave the memory once they are on disk.
    func keep(_ pages: Set<UUID>, for user: ObjectIdentifier) {
        inUse[user] = pages
        trim()
    }

    func release(_ user: ObjectIdentifier) {
        inUse[user] = nil
        trim()
    }

    private func trim() {
        guard root != nil else { return }
        let used = inUse.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
        for id in drawings.keys where !used.contains(id) && unsaved[id] == nil { drawings[id] = nil }
    }

    func removePage(_ page: UUID, note: UUID, persist: Bool) {
        drawings[page] = nil
        unsaved[page] = nil
        inkFiles[note]?[page] = nil
        if persist, let url = file(page, note) { disk.remove(url, turn: disk.turn()) }
    }

    /// A note and everything of it is deleted.
    func removeFolder(_ note: UUID, persist: Bool) {
        for (page, n) in unsaved where n == note { unsaved[page] = nil }
        documents[note] = nil
        recent.removeObject(forKey: note as NSUUID)
        printers.removeObject(forKey: note as NSUUID)
        inkFiles[note] = nil
        memory = memory.filter { !$0.key.hasPrefix(note.uuidString) }
        if persist, let f = folder(note) { disk.remove(f, turn: disk.turn()) }
    }

    /// The example is over: its pages are gone.
    func forgetMemory() {
        drawings = [:]
        unsaved = [:]
        documents = [:]
        recent.removeAllObjects()
        printers.removeAllObjects()
        inkFiles = [:]
        memory = [:]
        prints.removeAllObjects()
    }

    // MARK: Pictures on pages and stored originals

    static func pictureName(_ id: UUID) -> String { id.uuidString + ".jpg" }

    func setFile(_ data: Data, name: String, note: UUID, persist: Bool) throws {
        guard persist, let folder = folder(note) else { memory["\(note.uuidString)/\(name)"] = data; return }
        try disk.write(data, to: folder.appendingPathComponent(name), turn: disk.turn())
    }

    /// Where a file can be read from, on any thread.
    enum Source: Sendable {
        case file(URL), memory(Data)
        var data: Data? {
            switch self {
            case .file(let u): return try? Data(contentsOf: u, options: .mappedIfSafe)
            case .memory(let d): return d
            }
        }
    }

    func source(_ name: String, note: UUID) -> Source? {
        if let d = memory["\(note.uuidString)/\(name)"] { return .memory(d) }
        return folder(note).map { .file($0.appendingPathComponent(name)) }
    }

    /// For the preview and for sharing, under the name the student knows.
    func temporaryCopy(of name: String, note: UUID, title: String) -> URL? {
        guard let data = source(name, note: note)?.data else { return nil }
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>\n")
        let clean = title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(note.uuidString, isDirectory: true)
        let url = dir.appendingPathComponent((clean.isEmpty ? "Datei" : String(clean.prefix(80))) + "." + (name as NSString).pathExtension)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return url
        } catch { return nil }
    }

    func picture(_ id: UUID, note: UUID, maxPixel: Int) async -> UIImage? {
        guard let source = source(InkStore.pictureName(id), note: note) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            source.data.flatMap { TextRecognizer.downsampled($0, maxPixel: maxPixel) }.map { UIImage(cgImage: $0) }
        }.value
    }

    /// Pictures somebody deleted stay until the notebook is closed: until then "undo" can bring them back.
    func removePictures(of note: UUID, except used: Set<UUID>, persist: Bool) {
        guard persist, let folder = folder(note) else { return }
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "jpg" {
            guard let id = UUID(uuidString: f.deletingPathExtension().lastPathComponent), !used.contains(id) else { continue }
            try? FileManager.default.removeItem(at: f)
        }
    }

    // MARK: PDF underneath

    func setPDF(_ data: Data, document: PDFDocument, note: UUID, persist: Bool) throws {
        if persist, let folder = folder(note) {
            try disk.write(data, to: folder.appendingPathComponent("vorlage.pdf"), turn: disk.turn())
            recent.setObject(document, forKey: note as NSUUID)
        } else { documents[note] = document }
    }

    func pdf(note: UUID) -> PDFDocument? {
        if let d = documents[note] ?? recent.object(forKey: note as NSUUID) { return d }
        guard let url = folder(note)?.appendingPathComponent("vorlage.pdf"), let raw = try? Data(contentsOf: url, options: .mappedIfSafe),
              let d = PDFDocument(data: raw) else { return nil }
        recent.setObject(d, forKey: note as NSUUID)
        return d
    }

    /// The file itself, for reading and exporting away from the main thread.
    func pdfData(note: UUID) -> Data? {
        if let url = folder(note)?.appendingPathComponent("vorlage.pdf"), let raw = try? Data(contentsOf: url, options: .mappedIfSafe) { return raw }
        return documents[note]?.dataRepresentation()
    }

    /// Pixels per point of the small picture that is there first.
    static let previewScale: CGFloat = 0.6

    private func key(_ page: NotebookPage, _ scale: CGFloat) -> NSString { "\(page.id)|\(Int(scale * 100))" as NSString }
    func cachedPrint(_ page: NotebookPage, scale: CGFloat) -> UIImage? { prints.object(forKey: key(page, scale)) }

    /// The PDF page as a picture, whole or one part of it, drawn away from the main thread.
    func print(_ page: NotebookPage, note: UUID, scale: CGFloat, area: CGRect? = nil) async -> UIImage? {
        guard let index = page.pdfPage else { return nil }
        if area == nil, let ready = cachedPrint(page, scale: scale) { return ready }
        var printer = printers.object(forKey: note as NSUUID)
        if printer == nil, let data = pdfData(note: note) {
            printer = PDFPrinter(data)
            printers.setObject(printer!, forKey: note as NSUUID)
        }
        let size = CGSize(width: page.width, height: page.height)
        let image = await printer?.image(index, size: size, area: area, scale: scale)
        if area == nil, let image {
            prints.setObject(image, forKey: key(page, scale), cost: Int(size.width * scale * size.height * scale * 4))
        }
        return image
    }
}

/// Draws PDF pages with its own copy of the document, one after the other, so pen and scrolling never wait for it.
actor PDFPrinter {
    private let data: Data
    private var opened: PDFDocument?

    init(_ data: Data) { self.data = data }

    func image(_ index: Int, size: CGSize, area: CGRect?, scale: CGFloat) -> UIImage? {
        // Scrolled past meanwhile.
        guard !Task.isCancelled else { return nil }
        if opened == nil { opened = PDFDocument(data: data) }
        guard let page = opened?.page(at: index) else { return nil }
        return autoreleasepool {
            guard PageRenderer.drawsDirectly(page) else {
                return area != nil ? nil : page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
            }
            let part = area ?? CGRect(origin: .zero, size: size)
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: part.size, format: format).image { r in
                UIColor.white.setFill()
                r.fill(CGRect(origin: .zero, size: part.size))
                r.cgContext.translateBy(x: -part.minX, y: -part.minY)
                PageRenderer.drawPDF(page, area: CGRect(origin: .zero, size: size), in: r.cgContext)
            }
        }
    }
}
