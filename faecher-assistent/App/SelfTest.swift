#if DEBUG
import Foundation
import PDFKit
import PencilKit
import SwiftUI
import UIKit
import FaecherCore

/// Runs in the simulator on CI (scene "selftest", debug builds only): the parts of notebooks and the text editor
/// that need UIKit, PencilKit and a real disk. Works with its own files next to the example, which is never saved.
/// Writes "ok"/"FAIL" lines to Documents/selftest.txt; ci/screenshots.sh fails on a FAIL.
@MainActor
enum SelfTest {
    /// Written after every line: if the app crashes, the file says how far it came.
    private static var log: [String] = [] {
        didSet { try? log.joined(separator: "\n").write(to: URL.documentsDirectory.appending(path: "selftest.txt"), atomically: true, encoding: .utf8) }
    }

    private static func check(_ what: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        log.append((ok ? "ok   " : "FAIL ") + what + (ok || detail().isEmpty ? "" : " → " + detail()))
    }

    static func run() async {
        log = []
        await disk()
        await handwriting()
        await pdf()
        pens()
        await canvas()
        await thick()
        await pictures()
        await files()
        await scrolling()
        editor()
        speed()
        log.append("done")
    }

    private static func strokes(_ n: Int) -> PKDrawing { PKDrawing(strokes: Array(SampleInk.drawing.strokes.prefix(n))) }
    private static func files(_ note: UUID) -> [String] {
        let dir = URL.applicationSupportDirectory.appending(path: "Hefte/\(note.uuidString)")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    /// Written, closed, opened again: everything is still there, and deleting leaves nothing behind.
    private static func disk() async {
        let a = Store()
        a.addSubject(name: "Selbsttest", aliases: [])
        let subject = a.data.subjects.last!.id
        let n = a.addNotebook(subject: subject, paper: .ruled)
        let first = n.notebook!.pages[0].id
        a.inkChanged(strokes(40), page: first, note: n.id)
        a.editNotebook(n.id) { $0.pages[0].texts = [PageText(x: 20, y: 20, text: "Merke: Selbsttest")] }
        var second: UUID!
        a.editNotebook(n.id) { second = $0.addPage(after: 0).id }
        a.inkChanged(strokes(7), page: second, note: n.id)
        let copy = a.duplicatePage(first, note: n.id)
        a.savePending()

        let b = Store()
        check("notebook is there after a restart", b.note(n.id)?.notebook?.pages.count == 3, "\(String(describing: b.note(n.id)?.notebook?.pages.count))")
        func count(_ s: Store, _ p: UUID) -> Int { if case let .drawing(d) = s.ink.load(page: p, note: n.id) { return d.strokes.count }; return -1 }
        check("strokes are there after a restart", count(b, first) == 40 && count(b, second) == 7, "\(count(b, first)) \(count(b, second))")
        check("a copied page has its own strokes", copy.map { count(b, $0) } == 40)
        check("typed text on the page is searchable", b.note(n.id)?.body.contains("Merke: Selbsttest") == true, b.note(n.id)?.body ?? "nil")

        // The first reading loads Vision's model, which takes the simulator long.
        let clock = ContinuousClock()
        log.append("     first reading took \(await clock.measure { await b.finishReading(atMost: .seconds(120)) })")
        check("handwriting is read and searchable", b.note(n.id)?.body.contains("Tangente") == true, b.note(n.id)?.body ?? "nil")
        check("nothing left to read", b.note(n.id)?.notebook?.pagesToRead.isEmpty == true)

        b.removePage(second, note: n.id)
        check("a deleted page takes its file along", !files(n.id).contains(second.uuidString + ".ink"), files(n.id).joined(separator: " "))
        b.inkChanged(strokes(3), page: second, note: n.id)
        b.saveNow()
        check("a deleted page does not come back", !files(n.id).contains(second.uuidString + ".ink"))

        // Saved by itself a moment later, beside the main thread, and a newer change overtakes the older one.
        b.inkChanged(strokes(30), page: first, note: n.id)
        b.editNotebook(n.id) { $0.pages[0].texts = [PageText(x: 20, y: 20, text: "Von selbst gesichert")] }
        try? await Task.sleep(for: .milliseconds(1100))
        b.inkChanged(strokes(31), page: first, note: n.id)
        // A slow runner needs longer; on the iPad it is done after two seconds.
        var d = Store()
        // Everything is looked at in the same `d`: it reads the file when it is made, but the strokes only when asked.
        func hasAll(_ d: Store) -> Bool { b.isSaved && count(d, first) == 31 && d.note(n.id)?.body.contains("Von selbst gesichert") == true }
        for _ in 0..<20 where !hasAll(d) { try? await Task.sleep(for: .seconds(1)); d = Store() }
        check("saves by itself", count(d, first) == 31 && d.note(n.id)?.notebook?.pages[0].texts.first?.text == "Von selbst gesichert", "\(count(d, first)), saved: \(b.isSaved)")
        check("with the text for the search", d.note(n.id)?.body.contains("Von selbst gesichert") == true && b.isSaved, d.note(n.id)?.body ?? "nil")

        // A damaged file is reported and never written over.
        let file = URL.applicationSupportDirectory.appending(path: "Hefte/\(n.id.uuidString)/\(first.uuidString).ink")
        try? Data("kaputt".utf8).write(to: file)
        let c = Store()
        if case .unreadable = c.ink.load(page: first, note: n.id) { check("damaged strokes are noticed", true) } else { check("damaged strokes are noticed", false) }
        let (view, heard) = open(c.note(n.id)!, c.ink)
        await draw(view, stroke(x: 100, y: 100))
        check("nobody can write on a damaged page", heard.ink.isEmpty && view.canvas.drawing.strokes.count == 40, "\(heard.ink.count) \(view.canvas.drawing.strokes.count)")
        await draw(view, stroke(x: 100, y: 1000))
        check("but on the one below it", heard.ink.map(\.count) == [41], "\(heard.ink.map(\.count))")
        view.close()
        do { _ = try await PageRenderer.pdf(c.note(n.id)!, ink: c.ink); check("no PDF with a missing page", false) } catch { check("no PDF with a missing page", true) }

        var typed = Note(subjectID: subject, title: "Getippt", body: "a • b", format: nil)
        typed.format = TextFormat(spans: [TextSpan(.bold, start: 0, length: 1)])
        c.upsert(typed, edited: true)
        check("formatting is there after a restart", Store().note(typed.id)?.format == typed.format)

        c.removeSubject(subject)
        check("deleting a subject deletes its notebooks", files(n.id).isEmpty && Store().note(n.id) == nil, files(n.id).joined(separator: " "))
    }

    static func worksheet(pages: Int) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { r in
            for i in 1...pages {
                r.beginPage()
                let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 20)], text: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12)]
                ("Übungsblatt \(i): Tangenten" as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: title)
                for (k, line) in ["Aufgabe \(i)", "Bestimme die Gleichung der Tangente an f(x) = x² + \(i)x an der Stelle a = 1.", "a) Leite f ab.", "b) Berechne die Steigung an der Stelle a.", "c) Stelle die Tangentengleichung auf."].enumerated() {
                    (line as NSString).draw(at: CGPoint(x: 60, y: 110 + 60 * CGFloat(k)), withAttributes: text)
                }
                r.cgContext.stroke(CGRect(x: 60, y: 420, width: 475, height: 340))
            }
        }
    }

    /// Handwriting nobody asked to be read, found by the search a moment later. And untidy writing, as it really is.
    private static func handwriting() async {
        let s = Store(sample: true, fixedNow: Date())
        let subject = s.data.subjects[2].id
        let n = s.addNotebook(subject: subject, paper: .ruled), page = n.notebook!.pages[0].id
        s.inkChanged(SampleInk.drawing, page: page, note: n.id)
        for _ in 0..<60 where s.note(n.id)?.notebook?.pages[0].needsReading == true { try? await Task.sleep(for: .seconds(1)) }
        func found(_ q: String) -> SearchHit? { FileSearch.hits(q, in: [s.note(n.id)!]).first }
        check("what was just written is found without leaving the page", found("Tangente") != nil, s.note(n.id)?.body ?? "nil")
        for mess in [0.8, 1.6, 2.4] {
            var g = SystemRandomNumberGenerator()
            let untidy = PKDrawing(strokes: SampleInk.drawing.strokes.map { st in
                var points: [PKStrokePoint] = []
                let dx = CGFloat.random(in: -mess...mess, using: &g), dy = CGFloat.random(in: -mess...mess, using: &g)
                for p in st.path {
                    points.append(PKStrokePoint(location: CGPoint(x: p.location.x + dx + p.location.y * 0.12 + .random(in: -mess...mess, using: &g) / 3, y: p.location.y + dy + .random(in: -mess...mess, using: &g) / 3),
                                                timeOffset: p.timeOffset, size: p.size, opacity: p.opacity, force: p.force, azimuth: p.azimuth, altitude: p.altitude))
                }
                return PKStroke(ink: st.ink, path: PKStrokePath(controlPoints: points, creationDate: Date()))
            })
            s.inkChanged(untidy, page: page, note: n.id)
            await s.finishReading(atMost: .seconds(60))
            let words = ["Tangente", "Tangentengleichung", "Beispiel", "Steigung", "Ableitung", "Einsetzen", "Graphen"]
            let hits = words.map { w in found(w).map { $0.isSimilar ? w + "~" : w } ?? "-" }
            log.append("     untidy \(mess): \(hits.joined(separator: " ")) | \(s.note(n.id)!.body.replacingOccurrences(of: "\n", with: " / "))")
        }
    }

    private static func pdf() async {
        let s = Store(sample: true, fixedNow: Date())
        let subject = s.data.subjects[0].id
        guard let n = s.addNotebook(subject: subject, pdf: worksheet(pages: 3), title: "Blatt/7") else { return check("a PDF becomes a notebook", false) }
        check("a PDF becomes a notebook", n.notebook?.pages.count == 3 && abs(n.notebook!.pages[0].height - 842) < 1)
        await s.finishReading(atMost: .seconds(60))
        let read = s.note(n.id)!
        check("its text is searchable, page by page", read.text(ofPage: 1).contains("Aufgabe 2") && !read.text(ofPage: 1).contains("Aufgabe 3"), read.text(ofPage: 1))
        // What a strong model gets to see of a page: print and small letters have to be sharp.
        let seen = await s.pageImage(n.id, 2).flatMap { UIImage(data: $0.jpeg) }
        var seenText = ""
        if let seen { seenText = await TextRecognizer.recognize(seen) }
        check("a page as a picture can be read", seen.map { Int($0.size.width * $0.scale) } == 1240 && seenText.contains("Tangentengleichung"), "\(String(describing: seen?.size)) \(seenText)")
        s.inkChanged(strokes(20), page: read.notebook!.pages[1].id, note: n.id)
        do {
            let url = try await PageRenderer.pdf(s.note(n.id)!, ink: s.ink)
            let doc = PDFDocument(url: url)
            check("export: all pages, text stays text", doc?.pageCount == 3 && doc?.page(at: 2)?.string?.contains("Aufgabe 3") == true, doc?.page(at: 2)?.string ?? "nil")
            check("export: a slash in the name is no folder", url.lastPathComponent == "Blatt 7.pdf", url.lastPathComponent)
        } catch { check("export: all pages, text stays text", false, "\(error)") }
        check("a broken PDF is refused", s.addNotebook(subject: subject, pdf: Data("x".utf8), title: "x") == nil)
    }

    // MARK: The long canvas

    private final class Heard {
        var ink: [(page: UUID, count: Int, drawing: PKDrawing)] = []
        var current: [UUID] = []
        var added = 0
    }

    private static func open(_ n: Note, _ ink: InkStore, start: UUID? = nil, budget: Int = 6000, size: CGSize = CGSize(width: 800, height: 1000)) -> (NotebookCanvasView, Heard) {
        let heard = Heard()
        let v = NotebookCanvasView(noteID: n.id, pages: n.notebook!.pages, ink: ink, canWrite: true, start: start, budget: budget)
        v.events.ink = { d, page in
            heard.ink.append((page, d.strokes.count, d))
            ink.set(d, page: page, note: n.id)
        }
        v.events.current = { heard.current.append($0) }
        v.events.addPage = { heard.added += 1 }
        v.frame = CGRect(origin: .zero, size: size)
        window?.addSubview(v)
        v.layoutIfNeeded()
        return (v, heard)
    }

    private static var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }

    /// A short line, in points of the long sheet, newer than every other stroke.
    private static func stroke(x: CGFloat, y: CGFloat, mask: UIBezierPath? = nil, date: Date = Date()) -> PKStroke {
        let points = (0..<4).map { i in
            PKStrokePoint(location: CGPoint(x: x + CGFloat(i) * 20, y: y), timeOffset: Double(i) * 0.05, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: date), transform: .identity, mask: mask)
    }

    private static func change(_ v: NotebookCanvasView, _ d: PKDrawing) async {
        v.canvas.drawing = d
        v.canvasViewDrawingDidChange(v.canvas)
        try? await Task.sleep(for: .milliseconds(900))
    }

    private static func draw(_ v: NotebookCanvasView, _ s: PKStroke) async {
        v.canvas.tool = PKInkingTool(.pen)
        await change(v, PKDrawing(strokes: v.canvas.drawing.strokes + [s]))
    }

    /// The bar's pens as PencilKit's tools.
    private static func pens() {
        var kit = PenCase()
        for nib in PenCase.Nib.allCases {
            kit.nib = nib
            let t = kit.pencilKitTool as? PKInkingTool, r = nib.ink.validWidthRange
            log.append("info \(nib.rawValue): \(r.lowerBound)–\(r.upperBound), default \(nib.ink.defaultWidth), now \(t?.width ?? -1)")
            check("the \(nib.rawValue) writes in its colour and width", t?.inkType == nib.ink && t.map { abs($0.width - min(max(1.5 * nib.breadth, r.lowerBound), r.upperBound)) < 0.01 } == true && t?.color.rgb == kit.pen.currentColor, "\(String(describing: t))")
        }
        kit.pick(.marker)
        let m = PKInkingTool.InkType.marker
        log.append("info marker: \(m.validWidthRange), default \(m.defaultWidth)")
        check("the marker marks", (kit.pencilKitTool as? PKInkingTool)?.inkType == .marker)
        kit.pick(.eraser)
        check("the eraser takes whole strokes", (kit.pencilKitTool as? PKEraserTool)?.eraserType == .vector)
        kit.erasesStrokes = false
        check("or what it touches", (kit.pencilKitTool as? PKEraserTool)?.eraserType == .fixedWidthBitmap)
        kit.pick(.lasso)
        check("the lasso selects", kit.pencilKitTool is PKLassoTool)
        check("a colour survives being kept", UIColor(rgb: 0x1D4FB8).rgb == 0x1D4FB8)
    }

    private static func canvas() async {
        let ink = InkStore(root: nil)
        var n = Note.notebook(subjectID: UUID(), title: "Lang", paper: .grid, at: Date())
        n.notebook = Notebook(pages: [NotebookPage(), NotebookPage(width: 842, height: 474), NotebookPage(paper: .dots), NotebookPage(paper: .ruled)])
        let pages = n.notebook!.pages, ids = pages.map(\.id), frames = PageStack(pages).frames
        ink.set(strokes(12), page: ids[0], note: n.id)
        ink.set(strokes(5), page: ids[2], note: n.id)

        var (v, heard) = open(n, ink)
        try? await Task.sleep(for: .milliseconds(900))
        check("opening a notebook is no change", heard.ink.isEmpty && v.canvas.drawing.strokes.count == 17, "\(heard.ink.count) \(v.canvas.drawing.strokes.count)")

        // One more stroke, on the slide.
        await draw(v, stroke(x: 200, y: frames[1].minY + 50))
        let slide = heard.ink.last
        check("a stroke goes to its page", heard.ink.count == 1 && slide?.page == ids[1] && slide?.count == 1, "\(heard.ink.map { ($0.page == ids[1], $0.count) })")
        let at = slide?.drawing.bounds.midY ?? 0
        check("and lies there where it was drawn", abs(at - 50) < 3, "\(at)")

        // Beside the paper: neither shown nor stored.
        await draw(v, stroke(x: 10, y: 300))
        check("a stroke beside the paper disappears", heard.ink.count == 1 && v.canvas.drawing.strokes.count == 18, "\(heard.ink.count) \(v.canvas.drawing.strokes.count)")

        // Erased: one stroke of the first page is gone.
        heard.ink = []
        v.canvas.tool = PKEraserTool(.vector)
        await change(v, PKDrawing(strokes: Array(v.canvas.drawing.strokes.dropFirst())))
        check("erasing changes only its page", heard.ink.map(\.page) == [ids[0]] && heard.ink.first?.count == 11, "\(heard.ink.map { (ids.firstIndex(of: $0.page), $0.count) })")

        // Part of a stroke rubbed out: same place, same number, another mask.
        heard.ink = []
        var all = v.canvas.drawing.strokes
        let k = all.count - 1, s = all[k]
        all[k] = PKStroke(ink: s.ink, path: s.path, transform: s.transform, mask: UIBezierPath(rect: s.renderBounds.applying(s.transform.inverted()).insetBy(dx: 9, dy: 0)))
        await change(v, PKDrawing(strokes: all))
        check("rubbing out a part is noticed", heard.ink.map(\.page) == [ids[1]], "\(heard.ink.map { ids.firstIndex(of: $0.page) })")

        // Moved with the lasso from the slide to the last page.
        heard.ink = []
        all[k].transform = all[k].transform.concatenating(CGAffineTransform(translationX: 0, y: frames[3].minY + 200 - frames[1].minY))
        v.canvas.tool = PKLassoTool()
        await change(v, PKDrawing(strokes: all))
        check("moving to another page changes both", Set(heard.ink.map(\.page)) == [ids[1], ids[3]] && heard.ink.first { $0.page == ids[3] }?.count == 1, "\(heard.ink.map { (ids.firstIndex(of: $0.page), $0.count) })")

        // A page is put in between: everything below moves on.
        heard.ink = []
        v.flush()
        var more = pages
        more.insert(NotebookPage(), at: 1)
        v.setPages(more)
        try? await Task.sleep(for: .milliseconds(900))
        let last = PageStack(more).frames[4]
        check("a page in between moves the ink below it", heard.ink.isEmpty && v.canvas.drawing.strokes.contains { abs($0.renderBounds.midY - last.minY - 250) < 5 }, "\(heard.ink.count)")
        more.remove(at: 0)
        v.setPages(more)
        try? await Task.sleep(for: .milliseconds(900))
        check("deleting a page takes its ink along", heard.ink.isEmpty && v.canvas.drawing.strokes.count == 6, "\(heard.ink.count) \(v.canvas.drawing.strokes.count)")
        check("and shows the next one", v.current == more[0].id)
        v.show(more[2].id, animated: false)
        check("going to a page", heard.current.last == more[2].id && v.current == more[2].id)

        // The last stroke, and the notebook is gone before PencilKit reports it.
        v.canvas.drawing = PKDrawing(strokes: v.canvas.drawing.strokes + [stroke(x: 300, y: 100)])
        v.close()
        v.removeFromSuperview()
        try? await Task.sleep(for: .milliseconds(300))
        check("the last stroke before leaving is kept", heard.ink.last?.page == more[0].id && heard.ink.last?.count == 1, "\(heard.ink.map(\.count))")

        (v, heard) = open(n, ink)
        v.canvas.zoomScale = 3
        v.scrollViewDidZoom(v.canvas)
        let middle = CGPoint(x: 400, y: 1500)
        v.canvas.contentOffset = CGPoint(x: middle.x * 3 - 400, y: middle.y * 3 - 500)
        v.frame = CGRect(x: 0, y: 0, width: 800, height: 700)
        v.layoutIfNeeded()
        let now = CGPoint(x: (v.canvas.contentOffset.x + 400) / v.canvas.zoomScale, y: (v.canvas.contentOffset.y + 350) / v.canvas.zoomScale)
        check("zoom and place stay when the window changes", abs(v.canvas.zoomScale - 3) < 0.01 && abs(now.x - middle.x) < 2 && abs(now.y - middle.y) < 2, "\(v.canvas.zoomScale) \(now)")
        v.close()
        v.removeFromSuperview()
    }

    /// More strokes than the canvas takes at once: only the pages around the open one are live, and nothing gets lost.
    private static func thick() async {
        let ink = InkStore(root: nil)
        var n = Note.notebook(subjectID: UUID(), title: "Dick", paper: .grid, at: Date())
        n.notebook = Notebook(pages: (0..<30).map { _ in NotebookPage() })
        let ids = n.notebook!.pages.map(\.id), frames = PageStack(n.notebook!.pages).frames
        for id in ids { ink.set(strokes(40), page: id, note: n.id) }
        let (v, heard) = open(n, ink, budget: 200)
        check("thick: only the pages around are live", v.live.count == 5 && v.canvas.drawing.strokes.count == 200, "\(v.live.count) \(v.canvas.drawing.strokes.count)")

        // Written on a page whose ink is still a picture.
        await draw(v, stroke(x: 100, y: frames[12].minY + 100))
        check("thick: writing on a page that is not live adds to it", heard.ink.last?.page == ids[12] && heard.ink.last?.count == 41, "\(heard.ink.map(\.count))")
        await draw(v, stroke(x: 100, y: frames[12].minY + 140))
        v.canvas.tool = PKEraserTool(.vector)
        await change(v, PKDrawing(strokes: Array(v.canvas.drawing.strokes.dropLast(2))))
        check("thick: and taking it away again leaves the rest", heard.ink.last?.page == ids[12] && heard.ink.last?.count == 40, "\(heard.ink.map(\.count))")

        // How long the main thread is busy with one more stroke in a full canvas.
        for many in [6000, 15000] {
            let full = PKDrawing(strokes: (0..<many).map { stroke(x: CGFloat($0 % 25) * 20, y: CGFloat($0 / 25) * 20, date: Date(timeIntervalSince1970: 1_700_000_000)) })
            let bigInk = InkStore(root: nil), big = Note.notebook(subjectID: UUID(), title: "Voll", paper: .grid, at: Date())
            bigInk.set(full, page: big.notebook!.pages[0].id, note: big.id)
            let (w, _) = open(big, bigInk, budget: 20_000)
            try? await Task.sleep(for: .seconds(2))
            w.canvas.tool = PKInkingTool(.pen)
            w.canvas.drawing = PKDrawing(strokes: w.canvas.drawing.strokes + [stroke(x: 100, y: 100)])
            let took = ContinuousClock().measure { w.canvasViewDrawingDidChange(w.canvas) }
            log.append("     one more stroke with \(many) on the canvas: \(took)")
            w.close()
            w.removeFromSuperview()
        }

        // Many pictures of ink at once, next to a canvas that draws. This stood still for good before (`InkPictures`).
        let done = await withTaskGroup(of: Int.self) { g in
            for id in ids { g.addTask { @MainActor in await PageRenderer.image(n.notebook!.pages.first { $0.id == id }!, note: n.id, ink: ink, width: 92, scale: 3).size.width > 1 ? 1 : 0 } }
            g.addTask { try? await Task.sleep(for: .seconds(60)); return -1000 }
            var sum = 0
            for await one in g { sum += one; if sum == ids.count || sum < 0 { break } }
            g.cancelAll()
            return sum
        }
        check("many page pictures at once", done == ids.count, "\(done)")

        heard.ink = []
        v.show(ids[20], animated: false)
        for _ in 0..<40 where !v.live.contains(ids[20]) { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(1200))
        check("thick: the ink follows", v.live.contains(ids[20]) && !v.live.contains(ids[0]), "\(v.live.count)")
        check("thick: that is no change", heard.ink.isEmpty, "\(heard.ink.count)")
        await draw(v, stroke(x: 100, y: frames[20].minY + 100))
        check("thick: writing there", heard.ink.last?.page == ids[20] && heard.ink.last?.count == 41, "\(heard.ink.map(\.count))")
        v.close()
        v.removeFromSuperview()
    }

    // MARK: Pictures and files

    private static func pictures() async {
        let a = Store()
        a.addSubject(name: "Bilder", aliases: [])
        let subject = a.data.subjects.last!.id
        let n = a.addNotebook(subject: subject, paper: .blank), page = n.notebook!.pages[0]
        guard let made = await a.storePicture(ScreenshotScenes.blackboard(), note: n.id) else { return check("a picture is stored", false) }
        let (v, _) = open(n, a.ink)
        var heard: [PagePicture] = []
        v.events.pictures = { p, id in heard = p; a.setPictures(p, page: id, note: n.id) }
        v.addPicture(made.id, pixels: made.size)
        check("a new picture is on the page", heard.count == 1 && abs(heard[0].width - 357) < 1, "\(heard)")
        v.undoManager?.undo()
        check("undo takes it away", heard.isEmpty)
        v.undoManager?.redo()
        check("redo brings it back", heard.count == 1)
        // Scrolled away meanwhile: the page's views are gone, its history is not.
        var longer = a.note(n.id)!.notebook!.pages
        for _ in 0..<8 { longer.append(NotebookPage()) }
        v.setPages(longer)
        v.show(longer[8].id, animated: false)
        try? await Task.sleep(for: .milliseconds(300))
        v.undoManager?.undo()
        check("undo works on a page that is out of sight", heard.isEmpty, "\(heard.count)")
        v.undoManager?.redo()
        check("and redo", heard.count == 1, "\(heard.count)")
        v.close()
        v.removeFromSuperview()
        await a.finishReading(atMost: .seconds(60))
        a.saveNow()

        let b = Store()
        check("the picture is there after a restart", b.note(n.id)?.notebook?.pages[0].pictures.first?.id == made.id && files(n.id).contains(InkStore.pictureName(made.id)))
        check("what is on it can be found", FileSearch.hits("tangente", in: b.data.notes).contains { $0.noteID == n.id }, b.note(n.id)?.body ?? "nil")
        let image = await PageRenderer.image(b.note(n.id)!.notebook!.pages[0], note: n.id, ink: b.ink, width: 595, scale: 1)
        let p = b.note(n.id)!.notebook!.pages[0].pictures[0]
        check("it is on the page's picture", isGreen(image, CGPoint(x: p.x + 8, y: p.y + 8)) && !isGreen(image, CGPoint(x: p.x + 8, y: p.y - 8)))
        if let url = try? await PageRenderer.pdf(b.note(n.id)!, ink: b.ink), let out = PDFDocument(url: url)?.page(at: 0) {
            check("and in the PDF", isGreen(out.thumbnail(of: CGSize(width: 595, height: 842), for: .cropBox), CGPoint(x: p.x + 8, y: p.y + 8)))
        } else { check("and in the PDF", false) }
        if let copy = b.duplicatePage(page.id, note: n.id) {
            let its = b.note(n.id)!.notebook!.pages.first { $0.id == copy }!.pictures[0].id
            check("a copied page has its own picture", its != made.id && files(n.id).contains(InkStore.pictureName(its)))
        } else { check("a copied page has its own picture", false) }
        b.setPictures([], page: page.id, note: n.id)
        b.saveNow()
        b.removeUnusedPictures(of: n.id)
        check("a deleted picture leaves nothing behind", !files(n.id).contains(InkStore.pictureName(made.id)) && files(n.id).filter { $0.hasSuffix("jpg") }.count == 1, files(n.id).joined(separator: " "))
        b.removeSubject(subject)
    }

    private static func isGreen(_ image: UIImage, _ p: CGPoint) -> Bool {
        guard let cg = image.cgImage, let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        let w = CGFloat(cg.width), h = CGFloat(cg.height), x = p.x / image.size.width * w, y = p.y / image.size.height * h
        c.draw(cg, in: CGRect(x: -x, y: y - h + 1, width: w, height: h))
        guard let px = c.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return Int(px[1]) > Int(px[0]) + 20 && px[0] < 90
    }

    /// Word and PowerPoint files are packed; these are packed the same way.
    static func office(_ parts: [(String, String)]) -> Data {
        var out = Data(), dir = Data()
        func le(_ values: [(Int, Int)]) -> Data { Data(values.flatMap { v, n in (0..<n).map { UInt8((v >> (8 * $0)) & 255) } }) }
        for (name, text) in parts {
            let plain = Data(text.utf8), packed = (try? (plain as NSData).compressed(using: .zlib)) as Data? ?? plain, at = out.count
            let head = le([(20, 2), (0, 2), (8, 2), (0, 4), (0, 4), (packed.count, 4), (plain.count, 4), (name.utf8.count, 2), (0, 2)])
            out += le([(0x0403_4b50, 4)]) + head + Data(name.utf8) + packed
            dir += le([(0x0201_4b50, 4), (20, 2)]) + head + le([(0, 2), (0, 2), (0, 2), (0, 4), (at, 4)]) + Data(name.utf8)
        }
        let start = out.count, size = dir.count
        return out + dir + le([(0x0605_4b50, 4), (0, 4), (parts.count, 2), (parts.count, 2), (size, 4), (start, 4), (0, 2)])
    }

    static var docx: Data {
        let lines = ["Zusammenfassung Ableitungen", "Potenzregel: f(x) = xⁿ ⇒ f'(x) = n · xⁿ⁻¹", "Kettenregel: äußere Ableitung mal innere Ableitung", "Produktregel: u' · v + u · v'"]
        let body = lines.map { "<w:p><w:r><w:t>\($0)</w:t></w:r></w:p>" }.joined()
        return office([
            ("[Content_Types].xml", #"<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#),
            ("_rels/.rels", #"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#),
            ("word/document.xml", #"<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>"# + body + "</w:body></w:document>"),
        ])
    }

    private static func files() async {
        let a = Store()
        a.addSubject(name: "Ablage", aliases: [])
        let subject = a.data.subjects.last!.id
        func add(_ name: String, _ data: Data) async -> Note? {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? data.write(to: url)
            if case .added(let n) = await a.addFile(url, subject: subject) { return n }
            return nil
        }
        let word = await add("Regeln.docx", docx)
        check("Word: its text is read", word?.source == .file && word?.body.contains("Potenzregel") == true && word?.body.contains("Produktregel") == true, word?.body ?? "nil")
        check("Word: the file itself is kept", word.flatMap { a.ink.source($0.fileName!, note: $0.id)?.data } == docx)
        var pages: Note?
        let wordClock = ContinuousClock().now
        if let word, let url = a.ink.temporaryCopy(of: word.fileName!, note: word.id, title: word.title) { pages = await a.addPages(from: word.id, at: url) }
        check("Word becomes pages to write on", pages?.isNotebook == true && pages?.pageCount == 1, "\(pages?.pageCount ?? -1) pages, \(ContinuousClock().now - wordClock) \(OfficePDF.problem)")
        log.append("     Word to pages took \(ContinuousClock().now - wordClock) \(OfficePDF.problem)")
        await a.finishReading(atMost: .seconds(60))
        check("with the same text", pages.flatMap { a.note($0.id) }?.body.contains("Produktregel") == true, pages.flatMap { a.note($0.id)?.body } ?? "nil")
        check("the assistant reads only those", a.note(word!.id)?.isReadByAssistant == false && pages.flatMap { a.note($0.id)?.isReadByAssistant } == true)
        if let pages { a.deleteNote(pages.id); a.deleteForGood(pages.id) }
        a.setReadByAssistant(word!.id, true)
        let slides = await add("Folien.pptx", office((1...3).map { ("ppt/slides/slide\($0).xml", "<p:sld><a:p><a:r><a:t>Folie \($0) zur Weimarer Republik</a:t></a:r></a:p></p:sld>") }))
        check("PowerPoint: slide by slide", slides?.pageCount == 3 && slides.map { FileSearch.hits("folie 2", in: [$0]).map(\.page) } == [2], slides?.body ?? "nil")
        let text = await add("Vokabeln.txt", Data("the bank\r\ndas Ufer".utf8))
        check("a text file can be edited", text?.source == .typed && text?.body == "the bank\ndas Ufer", text?.body ?? "nil")
        let photo = await add("Tafel.png", UIImage(data: ScreenshotScenes.blackboard())!.pngData()!)
        check("a photo becomes a page to write on", photo?.isNotebook == true && photo?.source == .photo)
        let odd = await add("Aufnahme.xyz", Data([1, 2, 3]))
        check("an unknown file is kept too", odd?.source == .file && odd?.body == "")
        check("a broken PDF is not", await add("kaputt.pdf", Data("x".utf8)) == nil)
        await a.finishReading(atMost: .seconds(60))
        check("the photo's text is found", photo.map { p in FileSearch.hits("tangente", in: a.data.notes).contains { $0.noteID == p.id } } == true, photo.flatMap { a.note($0.id)?.body } ?? "nil")

        // The assistant gets what it may read, and only the fitting places.
        await a.ask("Wie lautet die Potenzregel?", subject: a.data.subject(subject)!)
        let answer = a.messages(for: subject).last
        check("answers name the file and how much was read", answer?.sources.first?.contains("Regeln") == true && answer?.read?.allFiles == 5, "\(answer?.sources ?? []) \(answer?.read?.line(byModel: false) ?? "nil")")
        a.setReadByAssistant(word!.id, false)
        await a.ask("Wie lautet die Potenzregel?", subject: a.data.subject(subject)!)
        check("a file that is switched off is not read", a.messages(for: subject).last?.sources.contains { $0.contains("Regeln") } == false, a.messages(for: subject).last?.text ?? "nil")

        // Several conversations, and one over all subjects.
        let firstChat = a.currentChat(for: subject)
        a.newChat(for: subject)
        check("a new chat starts empty", a.messages(for: subject).isEmpty && a.conversations(for: subject).count == 1)
        await a.ask("Was steht zur Weimarer Republik in den Folien?", subject: a.data.subject(subject)!)
        check("the history has both", a.conversations(for: subject).count == 2 && a.messages(for: subject).count == 2, "\(a.conversations(for: subject).map(\.title))")
        a.openChat(firstChat, for: subject)
        check("an older chat opens again", a.messages(for: subject).count == 4)
        await a.ask("Was steht zur Weimarer Republik in den Folien?", subject: .everything)
        let overall = a.messages(for: Subject.everything.id).last
        check("the chat over all subjects finds the file", overall?.refs?.contains { $0.note == slides!.id } == true && a.messages(for: subject).count == 4, overall?.text ?? "nil")
        a.deleteConversation(firstChat, for: subject)
        check("a chat can be deleted", a.conversations(for: subject).count == 1 && a.conversations(for: Subject.everything.id).count == 1)

        // Deleted, brought back, deleted for good.
        a.deleteNote(slides!.id)
        check("a deleted file is out of sight, but still there", a.note(slides!.id) == nil && !files(slides!.id).isEmpty)
        a.restoreNote(slides!.id)
        check("and can be brought back", a.note(slides!.id)?.pageCount == 3)
        a.deleteNote(odd!.id)
        a.deleteForGood(odd!.id)
        check("for good means the file too", files(odd!.id).isEmpty && a.data.trash.isEmpty)

        a.saveNow()
        let b = Store()
        check("the chats are there after a restart", b.messages(for: subject).count == 2 && b.messages(for: Subject.everything.id).count == 2)
        check("files are there after a restart", b.notes(for: subject).count == 4 && b.note(word!.id)?.isReadByAssistant == false)
        b.removeSubject(subject)
        check("and gone with their subject", files(word!.id).isEmpty && files(photo!.id).isEmpty)
    }

    /// Runs through a long script, half a screen every few pictures, and looks for moments the main thread stands still.
    private static func scrolling() async {
        final class Clock: NSObject {
            var gaps: [Double] = [], last: CFTimeInterval = 0, step: () -> Void = {}
            @objc func tick(_ l: CADisplayLink) {
                let now = CACurrentMediaTime()
                if last > 0 { gaps.append(now - last) }
                last = now
                step()
            }
        }
        let s = Store(sample: true, fixedNow: Date())
        guard let n = s.addNotebook(subject: s.data.subjects[0].id, pdf: worksheet(pages: 60), title: "Skript") else { return }
        for (i, p) in n.notebook!.pages.enumerated() where i % 3 == 0 { s.ink.set(strokes(60), page: p.id, note: n.id) }
        s.readingTask?.cancel()
        let (v, _) = open(n, s.ink, size: window?.bounds.size ?? CGSize(width: 1000, height: 1300))
        try? await Task.sleep(for: .seconds(1))
        let clock = Clock()
        clock.step = { v.canvas.contentOffset.y += 90 }
        let link = CADisplayLink(target: clock, selector: #selector(Clock.tick(_:)))
        link.add(to: .main, forMode: .common)
        try? await Task.sleep(for: .seconds(6))
        link.invalidate()
        let gaps = clock.gaps.sorted()
        guard gaps.count > 20 else { return check("scrolling", false, "\(gaps.count) pictures") }
        func ms(_ t: Double) -> String { String(format: "%.0f ms", t * 1000) }
        log.append("     scrolling through 60 PDF pages: \(gaps.count) pictures, usually \(ms(gaps[gaps.count / 2])), 95 % below \(ms(gaps[gaps.count * 95 / 100])), longest \(ms(gaps.last!)), at y \(Int(v.canvas.contentOffset.y))")
        check("scrolling never stands still for long", gaps[gaps.count * 95 / 100] < 0.05 && gaps.last! < 0.35, "95 %: \(ms(gaps[gaps.count * 95 / 100])), longest: \(ms(gaps.last!))")
        v.close()
        v.removeFromSuperview()
    }

    /// Types like the keyboard does: ask the delegate, insert, tell the delegate.
    private static func type(_ s: String, _ v: NoteTextView, _ c: RichTextController) {
        for ch in s {
            if c.textView(v, shouldChangeTextIn: v.selectedRange, replacementText: String(ch)) {
                let at = v.selectedRange.location
                v.textStorage.replaceCharacters(in: v.selectedRange, with: NSAttributedString(string: String(ch), attributes: v.typingAttributes))
                v.selectedRange = NSRange(location: at + String(ch).utf16.count, length: 0)
                c.textViewDidChange(v)
            }
        }
    }

    private static func editor() {
        func make(_ text: String, _ format: TextFormat? = nil) -> (NoteTextView, RichTextController, () -> (String, TextFormat)) {
            let v = NoteTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 600)), c = RichTextController()
            v.commands = c
            c.view = v
            var last = (text, format ?? TextFormat())
            c.onChange = { last = ($0, $1) }
            c.fill(text, format)
            v.delegate = c
            v.selectedRange = NSRange(location: v.text.utf16.count, length: 0)
            return (v, c, { last })
        }
        var (v, c, last) = make("1. eins\n2. zwei")
        v.selectedRange = NSRange(location: 7, length: 0)
        type("\nneu", v, c)
        check("editor: a list goes on and counts on", last().0 == "1. eins\n2. neu\n3. zwei", last().0)

        (v, c, last) = make("• a")
        type("\n\nText", v, c)
        check("editor: an empty item ends the list", last().0 == "• a\nText", last().0)

        (v, c, last) = make("Titel")
        c.toggle(.title)
        type("\nText", v, c)
        check("editor: after a title comes normal text", last().1.spans == [TextSpan(.title, start: 0, length: 5)], "\(last().1.spans)")

        (v, c, last) = make("fett und nicht")
        v.selectedRange = NSRange(location: 0, length: 4)
        c.toggle(.bold)
        check("editor: bold on a selection", last().1.spans == [TextSpan(.bold, start: 0, length: 4)], "\(last().1.spans)")
        c.toggle(.bold)
        check("editor: and off again", last().1.isEmpty)
        c.toggleList(.todo)
        check("editor: checklist on", last().0 == "☐ fett und nicht", last().0)

        // Text dropped in from Safari with its own font.
        (v, c, last) = make("Meins. ")
        let foreign = NSMutableAttributedString(string: "Fremd", attributes: [.font: UIFont(name: "Georgia-Bold", size: 31)!, .foregroundColor: UIColor.purple])
        foreign.append(NSAttributedString(string: "\u{FFFC}"))
        v.textStorage.append(foreign)
        v.selectedRange = NSRange(location: v.text.utf16.count, length: 0)
        c.textViewDidChange(v)
        type("x", v, c)
        let font = v.textStorage.attribute(.font, at: 8, effectiveRange: nil) as? UIFont
        check("editor: foreign text gets our font, bold stays", font?.familyName != "Georgia" && last().1.spans.contains { $0.style == .bold && $0.start == 7 }, "\(font?.familyName ?? "nil") \(last().1.spans)")
        check("editor: a pasted picture leaves no hole", last().0 == "Meins. Fremd x", last().0)
        let format = SampleData.make(now: Date()).notes.first { $0.format != nil }!
        (v, c, last) = make(format.body, format.format)
        type(" ", v, c)
        check("editor: formatting survives opening and typing", last().1 == format.format, "\(last().1.spans)")
    }

    private static func speed() {
        let s = Store(sample: true, fixedNow: Date())
        var n = Note.notebook(subjectID: s.data.subjects[0].id, title: "Dick", paper: .grid, at: Date())
        n.notebook = Notebook(pages: (0..<100).map { p in NotebookPage(handwriting: (0..<35).map { "Zeile \($0) auf Seite \(p) mit ein paar Worten" }.joined(separator: "\n")) })
        s.upsert(n)
        let clock = ContinuousClock()
        let keys = clock.measure { for i in 0..<50 { s.editNotebook(n.id) { $0.pages[50].texts = [PageText(x: 0, y: 0, text: "Taste \(i)")] } } }
        log.append("     100 pages: \(keys / 50) per key, \(clock.measure { s.syncNotebookTexts() }) to put the text together")
        check("typing stays quick in a thick notebook", keys / 50 < .milliseconds(8), "\(keys / 50)")
    }
}
#endif
