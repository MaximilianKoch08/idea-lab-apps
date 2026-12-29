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
    private static var log: [String] = []

    private static func check(_ what: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        log.append((ok ? "ok   " : "FAIL ") + what + (ok || detail().isEmpty ? "" : " → " + detail()))
    }

    static func run() async {
        log = []
        await disk()
        await pdf()
        await canvas()
        editor()
        speed()
        log.append("done")
        try? log.joined(separator: "\n").write(to: URL.documentsDirectory.appending(path: "selftest.txt"), atomically: true, encoding: .utf8)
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

        // A damaged file is reported and never written over.
        let file = URL.applicationSupportDirectory.appending(path: "Hefte/\(n.id.uuidString)/\(first.uuidString).ink")
        try? Data("kaputt".utf8).write(to: file)
        let c = Store()
        if case .unreadable = c.ink.load(page: first, note: n.id) { check("damaged strokes are noticed", true) } else { check("damaged strokes are noticed", false) }
        let view = PageCanvasView(page: c.note(n.id)!.notebook!.pages[0], pdfImage: nil, pdfPage: nil, loaded: c.ink.load(page: first, note: n.id), canWrite: true, session: NotebookSession())
        check("nobody can write on a damaged page", !view.canvas.drawingGestureRecognizer.isEnabled)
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

    private static func pdf() async {
        let s = Store(sample: true, fixedNow: Date())
        let subject = s.data.subjects[0].id
        guard let n = s.addNotebook(subject: subject, pdf: worksheet(pages: 3), title: "Blatt/7") else { return check("a PDF becomes a notebook", false) }
        check("a PDF becomes a notebook", n.notebook?.pages.count == 3 && abs(n.notebook!.pages[0].height - 842) < 1)
        await s.finishReading(atMost: .seconds(60))
        let read = s.note(n.id)!
        check("its text is searchable, page by page", read.text(ofPage: 1).contains("Aufgabe 2") && !read.text(ofPage: 1).contains("Aufgabe 3"), read.text(ofPage: 1))
        s.inkChanged(strokes(20), page: read.notebook!.pages[1].id, note: n.id)
        do {
            let url = try await PageRenderer.pdf(s.note(n.id)!, ink: s.ink)
            let doc = PDFDocument(url: url)
            check("export: all pages, text stays text", doc?.pageCount == 3 && doc?.page(at: 2)?.string?.contains("Aufgabe 3") == true, doc?.page(at: 2)?.string ?? "nil")
            check("export: a slash in the name is no folder", url.lastPathComponent == "Blatt 7.pdf", url.lastPathComponent)
        } catch { check("export: all pages, text stays text", false, "\(error)") }
        check("a broken PDF is refused", s.addNotebook(subject: subject, pdf: Data("x".utf8), title: "x") == nil)
    }

    private static func canvas() async {
        var reported: [Int] = []
        let session = NotebookSession()
        let v = PageCanvasView(page: NotebookPage(), pdfImage: nil, pdfPage: nil, loaded: .drawing(strokes(5)), canWrite: true, session: session)
        v.onInk = { reported.append($0.strokes.count) }
        v.frame = CGRect(x: 0, y: 0, width: 800, height: 1000)
        v.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        check("opening a page is no change", reported.isEmpty, "\(reported)")
        // The last stroke, and the page is gone before PencilKit reports it.
        v.canvas.drawing = strokes(6)
        v.close()
        try? await Task.sleep(for: .milliseconds(300))
        check("the last stroke before leaving is kept", reported.last == 6, "\(reported)")

        let w = PageCanvasView(page: NotebookPage(), pdfImage: nil, pdfPage: nil, loaded: .drawing(PKDrawing()), canWrite: true, session: session)
        w.frame = CGRect(x: 0, y: 0, width: 800, height: 1000)
        w.layoutIfNeeded()
        w.canvas.zoomScale = 3
        w.scrollViewDidZoom(w.canvas)
        let middle = CGPoint(x: 300, y: 400)
        w.canvas.contentOffset = CGPoint(x: middle.x * 3 - 400, y: middle.y * 3 - 500)
        w.frame = CGRect(x: 0, y: 0, width: 800, height: 700)
        w.layoutIfNeeded()
        let now = CGPoint(x: (w.canvas.contentOffset.x + 400) / w.canvas.zoomScale, y: (w.canvas.contentOffset.y + 350) / w.canvas.zoomScale)
        check("zoom and place stay when the window changes", abs(w.canvas.zoomScale - 3) < 0.01 && abs(now.x - middle.x) < 2 && abs(now.y - middle.y) < 2, "\(w.canvas.zoomScale) \(now)")
        w.close()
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
