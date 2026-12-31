import XCTest
@testable import FaecherCore

final class NotebookTests: XCTestCase {
    private let subject = Subject(name: "Mathe LK", colorIndex: 0, aliases: [])

    private func notebook(_ pages: [NotebookPage]) -> Note {
        var n = Note.notebook(subjectID: subject.id, title: "Heft Analysis", paper: .grid, at: Date())
        n.notebook = Notebook(pages: pages)
        n.syncNotebookText()
        return n
    }

    func testHandwritingIsFoundAndCitedWithItsPage() async {
        let n = notebook([
            NotebookPage(handwriting: "Kettenregel: äußere mal innere Ableitung"),
            NotebookPage(),
            NotebookPage(texts: [PageText(x: 10, y: 300, text: "unten"), PageText(x: 10, y: 20, text: "Merke: Tangente berührt den Graphen")],
                         handwriting: "Steigung der Tangente ist die Ableitung"),
        ])
        XCTAssertEqual(n.pageCount, 3)
        XCTAssertEqual(n.pageStarts, [0, 1, 1])
        XCTAssertEqual(n.body.components(separatedBy: "\n")[1], "Merke: Tangente berührt den Graphen")
        let r = await NotesSearchTutor().reply(to: "Was ist mit der Tangente?", subject: subject, notes: [n], deadlines: [], now: Date())
        XCTAssertEqual(r.sources, ["Heft Analysis, S. 3"])
        XCTAssertTrue(r.text.contains("Steigung der Tangente"))
    }

    func testPagesCanBeAddedCopiedAndRemovedButNeverAllOfThem() {
        var b = Notebook(pages: [NotebookPage(paper: .ruled, width: 700, height: 500, pdfPage: 0)])
        let second = b.addPage(after: 0)
        XCTAssertEqual(second.paper, .ruled)
        XCTAssertEqual(second.width, 700)
        XCTAssertNil(second.pdfPage)
        b.pages[1].texts = [PageText(x: 0, y: 0, text: "a")]
        let copy = b.duplicatePage(second.id)!
        XCTAssertEqual(b.pages.map(\.id), [b.pages[0].id, second.id, copy.id])
        XCTAssertNotEqual(copy.texts[0].id, b.pages[1].texts[0].id)
        XCTAssertTrue(b.removePage(b.pages[0].id))
        XCTAssertTrue(b.removePage(second.id))
        XCTAssertFalse(b.removePage(copy.id))
        XCTAssertFalse(b.removePage(UUID()))
        XCTAssertEqual(b.pages.count, 1)
    }

    func testAStaleReadingIsDropped() {
        var b = Notebook(pages: [NotebookPage(handwriting: "alt", needsReading: true)])
        let id = b.pages[0].id
        XCTAssertFalse(b.setReading(id, handwriting: "neu", pdfText: nil, stillCurrent: false))
        XCTAssertEqual(b.pages[0].handwriting, "alt")
        XCTAssertEqual(b.pagesToRead.count, 1)
        XCTAssertTrue(b.setReading(id, handwriting: " neu \n\n", pdfText: "Blatt"))
        XCTAssertEqual(notebook(b.pages).body, "Blatt\nneu")
        XCTAssertTrue(b.pagesToRead.isEmpty)
    }

    func testNotebookAndFormatSurviveSaving() throws {
        var n = notebook([NotebookPage(paper: .dots, texts: [PageText(x: 1, y: 2, text: "t", size: 19, bold: true, color: 2)])])
        n.format = TextFormat(spans: [TextSpan(.bold, start: 0, length: 3)])
        let data = AppData(subjects: [subject], notes: [n])
        XCTAssertEqual(try AppData.open(data.encoded()), .current(data))
        // Notes from before notebooks existed still load.
        let old = #"{"schemaVersion":3,"subjects":[],"notes":[{"id":"\#(UUID().uuidString)","subjectID":"\#(UUID().uuidString)","title":"a","body":"b","addedAt":0}]}"#
        guard case let .current(d) = try AppData.open(Data(old.utf8)) else { return XCTFail() }
        XCTAssertEqual(d.notes.count, 1)
        XCTAssertNil(d.notes[0].notebook)
        // An unknown paper from a later build is blank, not a lost note.
        XCTAssertEqual(try JSONDecoder().decode([PaperStyle].self, from: Data(#"["cornell","grid"]"#.utf8)), [.blank, .grid])
    }

    func testNothingTheStudentWroteIsDropped() async {
        let n = notebook((1...3).map { NotebookPage(texts: [PageText(x: 0, y: 0, text: "Aufgabe \($0)")], handwriting: $0 == 2 ? "1789\nSturm auf die Bastille" : "",
                                                    pdfText: "Schule am Park\nText der Seite \(["eins", "zwei", "drei"][$0 - 1])\n\($0)") })
        // The PDF's repeated header and page numbers go, "Aufgabe 2" and "1789" stay.
        XCTAssertEqual(n.text(ofPage: 1), "Text der Seite zwei\nAufgabe 2\n1789\nSturm auf die Bastille")
        XCTAssertEqual(n.text(ofPage: 2), "Text der Seite drei\nAufgabe 3")
        XCTAssertEqual(n.text(ofPage: 9), "")
        XCTAssertEqual(n.page(forLine: 3), 2)
        let empty = notebook([NotebookPage(), NotebookPage()])
        XCTAssertEqual(empty.body, "")
        XCTAssertEqual(empty.text(ofPage: 0), "")
        XCTAssertTrue(empty.notebook!.pages[0].looksEmpty)
    }

    func testTasksAreNoPageHeaders() {
        let pages = (1...4).map { "Mathe Q1 · Folie \($0)\nAufgabe \($0)\nInhalt \(["a", "b", "c", "d"][$0 - 1])\nb) Berechne die Steigung." }
        let lines = TextCleanup.clean(pages: pages).text.components(separatedBy: "\n")
        XCTAssertEqual(lines.filter { $0.hasPrefix("Aufgabe") }.count, 4)
        XCTAssertEqual(lines.filter { $0.hasPrefix("b)") }.count, 4)
        XCTAssertFalse(lines.contains { $0.contains("Folie") })
    }

    func testTextSizeSteps() {
        var t = PageText(x: 0, y: 0)
        t.step(by: 1); XCTAssertEqual(t.size, 19)
        t.step(by: 5); XCTAssertEqual(t.size, 25)
        t.step(by: -9); XCTAssertEqual(t.size, 12)
    }
}

final class TextFormatTests: XCTestCase {
    func testSpansAreJoinedCutAndSorted() {
        let f = TextFormat(spans: [TextSpan(.bold, start: 5, length: 5), TextSpan(.bold, start: 0, length: 5),
                                   TextSpan(.italic, start: 8, length: 90), TextSpan(.strike, start: 40, length: 2)], length: 12)
        XCTAssertEqual(f.spans, [TextSpan(.bold, start: 0, length: 10), TextSpan(.italic, start: 8, length: 4)])
    }

    func testRunsAndBack() {
        let f = TextFormat(spans: [TextSpan(.heading, start: 0, length: 4), TextSpan(.bold, start: 2, length: 6)])
        let runs = f.runs(length: 10)
        XCTAssertEqual(runs.map(\.range.location), [0, 2, 4, 8])
        XCTAssertEqual(runs[1].styles.list, [.heading, .bold])
        XCTAssertEqual(runs[3].styles.list, [])
        XCTAssertEqual(TextFormat(runs: runs), f)
        XCTAssertTrue(f.runs(length: 0).isEmpty)
    }
}

final class ListEditingTests: XCTestCase {
    private func apply(_ edits: [TextEdit], to s: String) -> String {
        let m = NSMutableString(string: s)
        for e in edits { m.replaceCharacters(in: e.range, with: e.replacement) }
        return m as String
    }
    private func at(_ i: Int, _ n: Int = 0) -> NSRange { NSRange(location: i, length: n) }

    func testReturnContinuesAndEndsLists() {
        XCTAssertEqual(ListEditing.returnPressed("• Effi", selection: at(6)), TextEdit(range: at(6), replacement: "\n• "))
        XCTAssertEqual(ListEditing.returnPressed("  9. Ü😀", selection: at(8)), TextEdit(range: at(8), replacement: "\n  10. "))
        XCTAssertEqual(ListEditing.returnPressed("☑ fertig", selection: at(8))?.replacement, "\n☐ ")
        XCTAssertEqual(ListEditing.returnPressed("a\n• ", selection: at(4)), TextEdit(range: at(2, 2), replacement: ""))
        XCTAssertNil(ListEditing.returnPressed("nur Text", selection: at(3)))
        XCTAssertNil(ListEditing.returnPressed("• Effi", selection: at(0)))   // before the marker
        XCTAssertNil(ListEditing.returnPressed("1914 begann", selection: at(11)))
        XCTAssertNil(ListEditing.returnPressed("", selection: at(0)))
    }

    func testDatesAreNoListsAndItemsBelowCountOn() {
        XCTAssertNil(ListEditing.returnPressed("3. Oktober 1990: Deutsche Einheit", selection: at(33)))
        XCTAssertNil(ListEditing.returnPressed("9. Nov. 1989", selection: at(12)))
        XCTAssertNotNil(ListEditing.returnPressed("3. Maister", selection: at(10)))
        let s = "1. a\n2. \n2. b\n3. c\n\n9. d"
        XCTAssertEqual(apply(ListEditing.renumber(s, after: 6), to: s), "1. a\n2. \n3. b\n4. c\n\n9. d")
        XCTAssertTrue(ListEditing.renumber("• a\n1. b", after: 0).isEmpty)
        XCTAssertTrue(ListEditing.renumber("", after: 0).isEmpty)
    }

    func testToggleSeveralLines() {
        let s = "Eins\n\nZwei\nDrei"
        let edits = ListEditing.toggle(.number, in: s, selection: at(1, 9))
        XCTAssertEqual(apply(edits, to: s), "1. Eins\n\n2. Zwei\nDrei")
        let on = "1. Eins\n\n2. Zwei"
        XCTAssertEqual(apply(ListEditing.toggle(.number, in: on, selection: at(0, 17)), to: on), "Eins\n\nZwei")
        XCTAssertEqual(apply(ListEditing.toggle(.todo, in: on, selection: at(0, 17)), to: on), "☐ Eins\n\n☐ Zwei")
        XCTAssertEqual(apply(ListEditing.toggle(.bullet, in: "", selection: at(0)), to: ""), "• ")
        XCTAssertEqual(apply(ListEditing.toggle(.bullet, in: "a\n", selection: at(2)), to: "a\n"), "a\n• ")
    }

    func testSelectionFollowsTheEdits() {
        let s = "Eins\nZwei", edits = ListEditing.toggle(.bullet, in: s, selection: at(4, 3))
        XCTAssertEqual(ListEditing.selection(at(4, 3), after: edits), at(6, 5))
        let back = ListEditing.toggle(.bullet, in: "• Eins", selection: at(1))
        XCTAssertEqual(ListEditing.selection(at(1), after: back), at(0))
    }

    func testCheckbox() {
        XCTAssertEqual(ListEditing.checkboxTapped("a\n☐ b", at: 2), TextEdit(range: at(2, 1), replacement: "☑"))
        XCTAssertEqual(ListEditing.checkboxTapped("☑ b", at: 0)?.replacement, "☐")
        XCTAssertNil(ListEditing.checkboxTapped("☐ b", at: 2))
        XCTAssertNil(ListEditing.checkboxTapped("• b", at: 0))
        XCTAssertNil(ListEditing.checkboxTapped("", at: 0))
    }

    func testSignsDoNotShowUpInAnswers() async {
        let s = Subject(name: "Bio", colorIndex: 0, aliases: [])
        let n = Note(subjectID: s.id, title: "Enzyme", body: "• Enzyme senken die Aktivierungsenergie\n☐ Enzyme wiederholen")
        let r = await NotesSearchTutor().reply(to: "Was machen Enzyme?", subject: s, notes: [n], deadlines: [], now: Date())
        XCTAssertFalse(r.text.contains("• •"), r.text)
        XCTAssertFalse(r.text.contains("☐"), r.text)
        XCTAssertEqual(GroundedPrompt.make(question: "Enzyme?", subjectName: "Bio", notes: [n])?.passages.first?.text.contains("☐"), false)
    }
}

final class CompoundSearchTests: XCTestCase {
    func testCompoundsAreFoundByTheirParts() async {
        let s = Subject(name: "Mathe", colorIndex: 0, aliases: [])
        let notes = [Note(subjectID: s.id, title: "Heft", body: "Tangentengleichung: t(x) = f'(a) · (x - a) + f(a)\nProtest gegen den Vertrag")]
        for q in ["Wie stelle ich die Gleichung der Tangente auf?", "Tangente?", "Welche Gleichungen gibt es?"] {
            let r = await NotesSearchTutor().reply(to: q, subject: s, notes: notes, deadlines: [], now: Date())
            XCTAssertTrue(r.text.contains("t(x)"), q + r.text)
            XCTAssertFalse(r.text.contains("Protest"), q)
        }
        XCTAssertEqual(NotesSearchTutor.Ranking.match("test", in: ["protest"]), 0)
        // The word itself beats a compound.
        XCTAssertEqual(NotesSearchTutor.Ranking.match("regel", in: ["regel", "kettenregel"]), 1)
        XCTAssertEqual(NotesSearchTutor.Ranking.match("regel", in: ["kettenregel"]), 0.6)
    }
}

final class HeadingTests: XCTestCase {
    func testAHeadingBringsTheLineBelow() async {
        let s = Subject(name: "Mathe", colorIndex: 0, aliases: [])
        var n = Note.notebook(subjectID: s.id, title: "Heft", paper: .grid, at: Date())
        n.notebook = Notebook(pages: [NotebookPage(handwriting: "Tangentengleichung\nt(x) = f'(a) (x - a) + f(a)"),
                                      NotebookPage(handwriting: "Normalengleichung"), NotebookPage(handwriting: "ganz andere Seite")])
        n.syncNotebookText()
        func ask(_ q: String) async -> String { await NotesSearchTutor().reply(to: q, subject: s, notes: [n], deadlines: [], now: Date()).text }
        let a = await ask("Tangentengleichung?"), b = await ask("Normalengleichung?")
        XCTAssertTrue(a.contains("• Tangentengleichung\n   t(x) = f'(a)"), a)
        XCTAssertFalse(b.contains("andere Seite"), b)
        XCTAssertFalse(NotesSearchTutor.isHeading("Enzyme senken die Energie."))
        XCTAssertFalse(NotesSearchTutor.isHeading("f'(x) = 2x"))
    }
}

final class FollowUpTests: XCTestCase {
    private let id = UUID()
    private let now = Date()
    private func chat(_ q: String, minutesAgo: Double = 2) -> [ChatMessage] {
        [ChatMessage(subjectID: id, role: .student, text: q, at: now.addingTimeInterval(-minutesAgo * 60)),
         ChatMessage(subjectID: id, role: .tutor, text: "Eine falsche Antwort über Vektoren.", at: now)]
    }

    func testWhatLeansOnTheQuestionBefore() {
        let c = chat("Was ist die Kettenregel?")
        for q in ["Und bei e-Funktionen?", "Warum?", "Kannst du das nochmal erklären?", "Welche Fehler macht man dabei?", "Und wie geht das mit der inneren Ableitung?"] {
            XCTAssertEqual(FollowUp.context(for: q, in: c, now: now), "Was ist die Kettenregel?", q)
        }
        for q in ["Was ist das Optimum?", "Wer ist Crampas?", "Welche Vitamine gibt es?", "Wann ist die nächste Klausur?", "Erklär mir die Produktregel"] {
            XCTAssertNil(FollowUp.context(for: q, in: c, now: now), q)
        }
        // A chat opened again from the history goes on where it was.
        XCTAssertEqual(FollowUp.context(for: "Warum?", in: chat("Was ist die Kettenregel?", minutesAgo: 4000), now: now), "Was ist die Kettenregel?")
        XCTAssertNil(FollowUp.context(for: "Warum?", in: [], now: now))
    }

    func testTheSearchUsesTheQuestionBefore() async {
        let s = Subject(name: "Mathe", colorIndex: 0, aliases: [])
        let notes = [Note(subjectID: s.id, title: "Regeln A", body: "Kettenregel: äußere mal innere Ableitung\nKettenregel, typischer Fehler: innere Ableitung vergessen"),
                     Note(subjectID: s.id, title: "Regeln B", body: "Produktregel, typischer Fehler: ein Summand fehlt")]
        let r = await NotesSearchTutor(previousQuestion: "Was ist die Kettenregel?").reply(to: "Und welcher Fehler passiert dabei?", subject: s, notes: notes, deadlines: [], now: now)
        XCTAssertEqual(r.sources, ["Regeln A"])
        XCTAssertTrue(r.text.contains("innere Ableitung vergessen"), r.text)
        let p = GroundedPrompt.make(question: "Und welcher Fehler passiert dabei?", previousQuestion: "Was ist die Kettenregel?", subjectName: "Mathe", notes: notes)!
        XCTAssertTrue(p.prompt.hasSuffix("Vorherige Frage: Was ist die Kettenregel?\nFrage: Und welcher Fehler passiert dabei?"))
        XCTAssertTrue(p.passages[0].text.contains("vergessen"))
    }
}
