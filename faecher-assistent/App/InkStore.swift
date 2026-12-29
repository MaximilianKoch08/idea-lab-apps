import Foundation
import Observation
import PDFKit
import PencilKit
import UIKit
import FaecherCore

/// The strokes of the notebooks: one file per page in "Hefte/<note>/<page>.ink", plus the PDF somebody writes on.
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
    @ObservationIgnored private var documents: [UUID: PDFDocument] = [:]
    @ObservationIgnored private var pdfImages: [UUID: UIImage] = [:]
    @ObservationIgnored private let root: URL?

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
        var ok = true
        for (page, note) in unsaved {
            guard let folder = folder(note), let url = file(page, note), let d = drawings[page] else { continue }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try d.dataRepresentation().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                unsaved[page] = nil
            } catch { ok = false }
        }
        return ok
    }

    /// Lets go of pages that are safely on disk: one PDF page is about 18 MB, a script has a hundred of them.
    func trim(keeping pages: Set<UUID>) {
        guard root != nil else { return }
        for id in drawings.keys where !pages.contains(id) && unsaved[id] == nil { drawings[id] = nil }
        for id in pdfImages.keys where !pages.contains(id) { pdfImages[id] = nil }
    }

    func removePage(_ page: UUID, note: UUID, persist: Bool) {
        drawings[page] = nil
        unsaved[page] = nil
        pdfImages[page] = nil
        if persist, let url = file(page, note) { try? FileManager.default.removeItem(at: url) }
    }

    func removeNotebook(_ note: UUID, persist: Bool) {
        for (page, n) in unsaved where n == note { unsaved[page] = nil }
        documents[note] = nil
        if persist, let f = folder(note) { try? FileManager.default.removeItem(at: f) }
    }

    /// The example is over: its pages are gone.
    func forgetMemory() {
        drawings = [:]
        unsaved = [:]
        documents = [:]
        pdfImages = [:]
    }

    // MARK: PDF underneath

    func setPDF(_ data: Data, document: PDFDocument, note: UUID, persist: Bool) throws {
        if persist, let folder = folder(note) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent("vorlage.pdf"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        documents[note] = document
    }

    func pdf(note: UUID) -> PDFDocument? {
        if let d = documents[note] { return d }
        guard let url = folder(note)?.appendingPathComponent("vorlage.pdf"), let raw = try? Data(contentsOf: url),
              let d = PDFDocument(data: raw) else { return nil }
        documents[note] = d
        return d
    }

    /// The file itself, for reading and exporting away from the main thread.
    func pdfData(note: UUID) -> Data? {
        if let url = folder(note)?.appendingPathComponent("vorlage.pdf"), let raw = try? Data(contentsOf: url, options: .mappedIfSafe) { return raw }
        return documents[note]?.dataRepresentation()
    }

    /// The PDF page as a picture, three pixels per point: sharp when zoomed in, and only pages in view are kept.
    func pdfImage(page: NotebookPage, note: UUID) -> UIImage? {
        guard let index = page.pdfPage else { return nil }
        if let i = pdfImages[page.id] { return i }
        guard let p = pdf(note: note)?.page(at: index) else { return nil }
        let image = p.thumbnail(of: CGSize(width: page.width * 3, height: page.height * 3), for: .cropBox)
        pdfImages[page.id] = image
        return image
    }
}
