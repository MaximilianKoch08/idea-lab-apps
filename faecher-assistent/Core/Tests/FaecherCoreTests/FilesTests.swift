import XCTest
@testable import FaecherCore

final class PictureTests: XCTestCase {
    func testPicturesAreReadableAndOldPagesStillOpen() throws {
        var b = Notebook(pages: [NotebookPage(texts: [PageText(x: 0, y: 0, text: "Tafel vom Montag")], handwriting: "meine Zeile", needsReading: true)])
        var p = PagePicture.placed(pixelWidth: 4000, pixelHeight: 3000, on: b.pages[0], around: 400)
        XCTAssertEqual(p.width, 357, accuracy: 0.1)
        XCTAssertEqual(p.y + p.height / 2, 400, accuracy: 0.1)
        b.pages[0].pictures = [p]
        XCTAssertFalse(b.pages[0].looksEmpty)
        XCTAssertTrue(b.setReading(b.pages[0].id, handwriting: "meine Zeile", pdfText: nil, pictures: [p.id: "Zitronensäurezyklus\n1937"]))
        var n = Note.notebook(subjectID: UUID(), title: "Bio", paper: .grid, at: Date())
        n.notebook = b
        n.syncNotebookText()
        XCTAssertEqual(n.body, "Tafel vom Montag\nZitronensäurezyklus\n1937\nmeine Zeile")
        XCTAssertEqual(try JSONDecoder().decode(Notebook.self, from: JSONEncoder().encode(b)), b)

        // A page as version 4 saved it, without pictures.
        let old = #"{"id":"\#(UUID().uuidString)","paper":"grid","width":595,"height":842,"texts":[],"handwriting":"a","pdfText":"","needsReading":false}"#
        XCTAssertEqual(try JSONDecoder().decode(NotebookPage.self, from: Data(old.utf8)).pictures, [])

        // Turned around its middle, then all the way back.
        let before = p
        p.turn()
        XCTAssertEqual(p.width, before.height, accuracy: 0.01)
        XCTAssertEqual(p.x + p.width / 2, before.x + before.width / 2, accuracy: 0.01)
        p.turn(); p.turn(); p.turn()
        XCTAssertEqual(p.turns, 0)
        XCTAssertEqual(p.x, before.x, accuracy: 0.01)

        p.resize(toWidth: 9000, page: b.pages[0])
        XCTAssertEqual(p.width, 595)
        p.resize(toWidth: 1, page: b.pages[0])
        XCTAssertEqual(p.width, 40)
        XCTAssertEqual(p.height, 30, accuracy: 0.01)
        p.move(dx: 99_999, dy: -99_999, page: b.pages[0])
        XCTAssertEqual(p.x, 571)
        XCTAssertEqual(p.y, 24 - p.height, accuracy: 0.01)
        // A tall screenshot still fits on the page.
        let tall = PagePicture.placed(pixelWidth: 1000, pixelHeight: 9000, on: b.pages[0], around: 0)
        XCTAssertLessThanOrEqual(tall.height, 842)
        XCTAssertEqual(tall.y, 12)
    }

    func testACopiedPageHasItsOwnPictures() {
        var b = Notebook(pages: [NotebookPage(pictures: [PagePicture(x: 1, y: 2, width: 3, height: 4, text: "t")])])
        let copy = b.duplicatePage(b.pages[0].id)!
        XCTAssertNotEqual(copy.pictures[0].id, b.pages[0].pictures[0].id)
        XCTAssertEqual(copy.pictures[0].text, "t")
    }
}

final class FileSearchTests: XCTestCase {
    private let s = UUID()
    private func note(_ title: String, _ body: String, starts: [Int]? = nil, daysAgo: Double = 0) -> Note {
        Note(subjectID: s, title: title, body: body, addedAt: Date(timeIntervalSinceNow: -daysAgo * 86400), pageCount: starts?.count, pageStarts: starts)
    }

    func testPagesWordsAndOrder() {
        let heft = note("Heft Analysis", "Kettenregel\näußere mal innere Ableitung\nProduktregel\nu'v + uv'\n\nÜbung zur Ableitung der Umkehrfunktion", starts: [0, 2, 4], daysAgo: 3)
        let blatt = note("Übungsblatt 7", "Leite ab.", daysAgo: 9)
        let all = [blatt, heft]
        // Part of a word, small letters, no dots: the file named so first, then the page.
        XCTAssertEqual(FileSearch.hits("ubung", in: all).map(\.page), [nil, 3])
        XCTAssertEqual(FileSearch.hits("ubung", in: all).first?.noteID, blatt.id)
        // All words on one page.
        XCTAssertEqual(FileSearch.hits("innere ableitung", in: all).map(\.page), [1])
        XCTAssertEqual(FileSearch.hits("innere produktregel", in: all), [])
        // One word in the name, one on the page.
        XCTAssertEqual(FileSearch.hits("analysis produktregel", in: all).map(\.page), [2])
        XCTAssertEqual(FileSearch.hits("  ", in: all), [])
        XCTAssertEqual(FileSearch.hits("xyz", in: all), [])
    }

    func testSnippetAndMarks() {
        let line = "Am Anfang steht viel, was niemand sucht, und dann kommt endlich der Übergang zur Weimarer Republik, danach geht es noch lange weiter mit anderen Dingen, die keiner braucht."
        let hit = FileSearch.hits("weimar", in: [note("G", line)])[0]
        XCTAssertTrue(hit.snippet.hasPrefix("… "), hit.snippet)
        XCTAssertTrue(hit.snippet.contains("Weimarer Republik"))
        XCTAssertLessThan(hit.snippet.count, 120)
        let marks = FileSearch.matches("übergang WEIMAR", in: hit.snippet).map { String(hit.snippet[$0]) }
        XCTAssertEqual(Set(marks), ["Übergang", "Weimar"])
        // Characters that fold to more than one must not shift the marks.
        let s = "Straße ﬁn ß Größe"
        XCTAssertEqual(FileSearch.matches("größe", in: s).map { String(s[$0]) }, ["Größe"])
    }

    func testManyPagesStayFast() {
        let body = (0..<4000).map { "Zeile \($0) mit ein paar ganz normalen Wörtern darin" }.joined(separator: "\n")
        let big = note("Skript", body, starts: Array(stride(from: 0, to: 4000, by: 40)))
        let start = Date()
        XCTAssertEqual(FileSearch.hits("zeile normalen", in: [big]).count, 3)
        _ = FileSearch.hits("nichtda", in: [big])
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        print("search over 100 pages twice: \(Date().timeIntervalSince(start)) s (debug build)")
    }
}

final class OfficeTextTests: XCTestCase {
    /// A zip with uncompressed entries.
    static func zip(_ files: [(String, String)]) -> Data {
        var out = Data(), dir = Data()
        func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8((v >> (8 * $0)) & 255) }) }
        for (name, text) in files {
            let body = Data(text.utf8), offset = out.count
            var head = Data()
            for (v, n) in [(20, 2), (0, 2), (0, 2), (0, 4), (0, 4), (body.count, 4), (body.count, 4), (name.utf8.count, 2), (0, 2)] { head += le(v, n) }
            out += le(0x0403_4b50, 4)
            out += head
            out += Data(name.utf8)
            out += body
            dir += le(0x0201_4b50, 4)
            dir += le(20, 2)
            dir += head
            for (v, n) in [(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)] { dir += le(v, n) }
            dir += Data(name.utf8)
        }
        let start = out.count
        let size = dir.count
        out += dir
        for (v, n) in [(0x0605_4b50, 4), (0, 4), (files.count, 2), (files.count, 2), (size, 4), (start, 4), (0, 2)] { out += le(v, n) }
        return out
    }

    func testWordAndPowerPoint() {
        let word = OfficeTextTests.zip([("[Content_Types].xml", "<x/>"), ("word/document.xml", """
            <?xml version="1.0"?><w:document><w:body><w:p w:rsid="1"><w:pPr><w:b/></w:pPr><w:r><w:t>Q1: Weimar &amp; mehr</w:t></w:r></w:p>\
            <w:p><w:r><w:t xml:space="preserve">Artikel </w:t></w:r><w:r><w:t>48</w:t><w:br/><w:t>zweite Zeile &#228;</w:t></w:r></w:p><w:p/></w:body></w:document>
            """)])
        XCTAssertEqual(OfficeText.pages(word) { _, _ in nil }, ["Q1: Weimar & mehr\nArtikel 48\nzweite Zeile ä"])
        func slide(_ t: String) -> String { "<p:sld><a:p><a:r><a:t>\(t)</a:t></a:r></a:p></p:sld>" }
        let show = OfficeTextTests.zip([("ppt/slides/slide10.xml", slide("zehn")), ("ppt/slides/slide2.xml", slide("zwei")), ("ppt/slides/slide1.xml", slide("eins")),
                                        ("ppt/slides/_rels/slide1.xml.rels", "x")])
        XCTAssertEqual(OfficeText.pages(show) { _, _ in nil }, ["eins", "zwei", "zehn"])
    }

    func testSlideTitlesAreNoHeaders() {
        let slides = (1...3).map { "Folie \($0) zur Weimarer Republik" }
        XCTAssertEqual(TextCleanup.clean(pages: slides, headers: false).pageStarts, [0, 1, 2])
        XCTAssertEqual(TextCleanup.clean(pages: slides).text, slides.joined(separator: "\n"))
        XCTAssertEqual(TextCleanup.clean(pages: ["Kopf, Seite 1\na", "Kopf, Seite 2\nb", "Kopf, Seite 3\nc"]).text, "a\nb\nc")
    }

    func testBrokenFilesAreRefusedNotCrashing() {
        let good = OfficeTextTests.zip([("word/document.xml", "<w:p><w:t>a</w:t></w:p>")])
        XCTAssertNil(OfficeText.pages(Data()) { _, _ in nil })
        XCTAssertNil(OfficeText.pages(Data("kein zip, aber lang genug für alles".utf8)) { _, _ in nil })
        for cut in stride(from: 0, to: good.count, by: 1) {
            _ = OfficeText.pages(good.prefix(cut)) { _, _ in nil }
            var bent = good
            bent[bent.startIndex + cut] = 255
            _ = OfficeText.pages(bent) { d, _ in d }
        }
        XCTAssertEqual(OfficeText.unescape("a &nbsp; & b &#x1F600; &#99999999;"), "a &nbsp; & b 😀 &#99999999;")
    }
}

final class SecondLookTests: XCTestCase {
    private final class Model: TextGenerator, @unchecked Sendable {
        var answers: [GeneratedAnswer]
        let words: [String]
        var prompts: [String] = [], asked: [String] = []
        init(_ answers: [GeneratedAnswer], words: [String]) { self.answers = answers; self.words = words }
        func generate(instructions: String, prompt: String) async throws -> GeneratedAnswer { prompts.append(prompt); return answers.removeFirst() }
        func searchWords(instructions: String, prompt: String) async throws -> [String] { asked.append(prompt); return words }
    }
    private let s = Subject(name: "Mathe", colorIndex: 0, aliases: [])
    private let ids = [UUID(), UUID()]
    private var notes: [Note] {
        [Note(id: ids[0], subjectID: s.id, title: "Heft", body: "Die Steigung der Tangente ist die Ableitung an dieser Stelle."),
         Note(id: ids[1], subjectID: s.id, title: "Stochastik", body: "Ein Baumdiagramm zeigt alle Pfade.")]
    }
    private func ask(_ q: String, _ m: Model) async -> TutorReply { await GroundedTutor(generator: m).reply(to: q, subject: s, notes: notes, deadlines: [], now: Date()) }

    func testLooksAgainWithOtherWords() async {
        let m = Model([.sentences([GroundedSentence(text: "Die Steigung der Tangente ist die Ableitung an dieser Stelle.", passages: [1])])], words: ["Steigung", "Ableitung"])
        let r = await ask("Wie steil verläuft der Graph?", m)
        XCTAssertEqual(r.origin, .model)
        XCTAssertEqual(r.read, ReadReport(files: 1, allFiles: 2, words: 10, allWords: 15, lookedTwice: true))
        XCTAssertEqual(r.read?.line(byModel: true), "Gelesen: 1 von 2 Dateien, 10 von 15 Wörtern")
        XCTAssertEqual(r.read?.line(byModel: false), "Durchsucht: alle 2 Dateien")
        XCTAssertEqual(r.refs, [SourceRef(note: notes[0].id)])
        // Only names of files are shown for this, never what is in them.
        XCTAssertTrue(m.asked[0].contains("- Stochastik"))
        XCTAssertFalse(m.asked[0].contains("Baumdiagramm"))
    }

    func testOnlyOnceAndOnlyWhenItHelps() async {
        // Found right away: no second look.
        let a = Model([.sentences([GroundedSentence(text: "Die Steigung der Tangente ist die Ableitung an dieser Stelle.", passages: [1])])], words: ["x"])
        let r = await ask("Was ist die Steigung der Tangente?", a)
        XCTAssertEqual(r.read?.lookedTwice, false)
        XCTAssertTrue(a.asked.isEmpty)
        // Not covered, looked again, still not covered: two rounds, then the search.
        let b = Model([.text(GroundedPrompt.notCoveredMarker), .text(GroundedPrompt.notCoveredMarker)], words: ["Baumdiagramm"])
        let r2 = await ask("Was ist die Tangente eines Kreises?", b)
        XCTAssertEqual(b.prompts.count, 2)
        XCTAssertTrue(r2.text.hasPrefix("In den passenden Stellen steht die Antwort so nicht."), r2.text)
        // Nothing found, no other words: says so.
        let c = Model([], words: [])
        let r3 = await ask("Wer war Napoleon?", c)
        XCTAssertEqual(r3.text, "Dazu steht nichts in deinen 2 Dateien zu Mathe.")
        XCTAssertNil(r3.read)
    }
}

final class PageStackTests: XCTestCase {
    private func stack() -> PageStack {
        // A4, a wide slide, A4.
        PageStack([NotebookPage(), NotebookPage(width: 842, height: 474), NotebookPage()])
    }

    func testPagesLieInTheMiddleBelowEachOther() {
        let s = stack()
        XCTAssertEqual(s.size.width, 842)
        XCTAssertEqual(s.frames[0], CGRect(x: 123.5, y: 0, width: 595, height: 842))
        XCTAssertEqual(s.frames[1].minY, 842 + PageStack.gap)
        XCTAssertEqual(s.size.height, 842 + 474 + 842 + 2 * PageStack.gap)
        XCTAssertEqual(PageStack([]).size.width, 595)
    }

    func testWhichPage() {
        let s = stack()
        XCTAssertEqual([-50, 0, 841, 844, 854, 1300, 1400, 99_999].map(s.index(at:)), [0, 0, 0, 0, 1, 1, 2, 2])
        XCTAssertEqual(s.indices(in: CGRect(x: 0, y: 800, width: 100, height: 100)), 0..<2)
        XCTAssertEqual(s.mostVisible(in: CGRect(x: 0, y: 800, width: 100, height: 500)), 1)
        XCTAssertEqual(s.mostVisible(in: CGRect(x: 0, y: 100, width: 100, height: 800)), 0)
        // A stroke in the gap belongs to somebody, but it is on no paper.
        let gap = CGRect(x: 300, y: 845, width: 20, height: 4)
        XCTAssertEqual(s.owner(of: gap), 0)
        XCTAssertFalse(s.touchesPaper(gap))
        XCTAssertFalse(s.touchesPaper(CGRect(x: 10, y: 100, width: 50, height: 50)))   // left of the A4 page
        XCTAssertTrue(s.touchesPaper(CGRect(x: 10, y: 900, width: 50, height: 0)))      // a level line on the slide
        XCTAssertTrue(s.touchesPaper(CGRect(x: 100, y: 100, width: 50, height: 50)))
    }

    func testWindow() {
        // Everything fits: everything is live.
        XCTAssertEqual(PageStack.window(around: 2, weights: [10, 0, 5, 0, 7], budget: 100), 0..<5)
        // Thick: outwards from the open page, the neighbours always.
        XCTAssertEqual(PageStack.window(around: 5, weights: Array(repeating: 1000, count: 40), budget: 5000), 3..<8)
        XCTAssertEqual(PageStack.window(around: 0, weights: Array(repeating: 9000, count: 40), budget: 5000), 0..<2)
        // A heavy page on one side does not stop the other side.
        XCTAssertEqual(PageStack.window(around: 2, weights: [9000, 10, 10, 10, 10, 10], budget: 5000), 1..<6)
        XCTAssertEqual(PageStack.window(around: 0, weights: [], budget: 5), 0..<0)
    }

    func testSourceLink() {
        let a = Note(subjectID: UUID(), title: "Folien Analysis", body: ""), b = Note(subjectID: UUID(), title: "Heft, S. 3", body: "")
        XCTAssertEqual(SourceLink.find("[2] Folien Analysis, S. 4", in: [a, b])?.note, a.id)
        XCTAssertEqual(SourceLink.find("[2] Folien Analysis, S. 4", in: [a, b])?.page, 4)
        XCTAssertEqual(SourceLink.find("Folien Analysis", in: [a, b])?.note, a.id)
        XCTAssertNil(SourceLink.find("Folien Analysis", in: [a, b])?.page)
        XCTAssertEqual(SourceLink.find("Heft, S. 3", in: [a, b])?.note, b.id)
        XCTAssertNil(SourceLink.find("Heft, S. 3", in: [a, b])?.page)
        XCTAssertEqual(SourceLink.find("[1] Heft, S. 3, S. 12", in: [a, b])?.page, 12)
        XCTAssertNil(SourceLink.find("Gelöscht, S. 1", in: [a, b]))
    }
}


final class CriticTests: XCTestCase {
    private let s = Subject(name: "Mathe", colorIndex: 0, aliases: [])

    func testTwoFilesWithTheSameNameStayApart() async {
        let a = Note(subjectID: s.id, title: "Scan vom 10.12.", body: "Die Kettenregel gilt für verkettete Funktionen.")
        let b = Note(subjectID: s.id, title: "Scan vom 10.12.", body: "Seite eins\nZur Kettenregel gibt es drei Aufgaben.", pageCount: 2, pageStarts: [0, 1])
        let r = NotesSearchTutor().notesReply(to: "Was ist die Kettenregel?", subject: s, notes: [a, b])
        XCTAssertEqual(Set(r.refs), [SourceRef(note: a.id), SourceRef(note: b.id, page: 2)])
        XCTAssertEqual(r.sources.count, r.refs.count)
        let old = try? JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(ChatMessage(subjectID: s.id, role: .tutor, text: "x", refs: r.refs)))
        XCTAssertEqual(old?.refs, r.refs)
    }

    func testStellenIsNotTheStelle() async {
        let n = Note(subjectID: s.id, title: "Heft", body: "Tangentengleichung\nTangente an den Graphen im Punkt P\nt(x) = f'(a) · (x − a) + f(a)\n2. Steigung an der Stelle 1: f'(1) = 1")
        let r = NotesSearchTutor().notesReply(to: "Wie stelle ich die Gleichung der Tangente auf?", subject: s, notes: [n])
        XCTAssertFalse(r.text.contains("Stelle 1"), r.text)
        XCTAssertTrue(r.text.contains("t(x) = f'(a)"), r.text)
        XCTAssertTrue(NotesSearchTutor.queryTerms("Was ist die Steigung an der Stelle 1?").contains(NotesSearchTutor.stem("stelle")))
    }

    func testNumberedHeadingsStayPageNumbersGo() {
        let sheets = (1...4).map { "Übungsblatt \($0): Tangenten\nAufgabe 1\nLeite f\($0) ab.\nHerr Albrecht, Blatt \($0)" }
        XCTAssertEqual(TextCleanup.clean(pages: sheets).text.components(separatedBy: "\n").first, "Übungsblatt 1: Tangenten")
        XCTAssertFalse(TextCleanup.clean(pages: sheets).text.contains("Albrecht"))
        let slides = (1...4).map { "Analysis Q1 Folie \($0)\nInhalt \($0) a\nmehr\nund mehr" }
        XCTAssertFalse(TextCleanup.clean(pages: slides).text.contains("Folie"))
        let same = (1...4).map { "Gymnasium Neuss\nThema \($0) genau" }
        XCTAssertFalse(TextCleanup.clean(pages: same).text.contains("Gymnasium"))
    }

    func testAllPagesAreCounted() {
        let n = Note(subjectID: s.id, title: "Skript", body: Array(repeating: "Vektor hier", count: 40).joined(separator: "\n"), pageCount: 40, pageStarts: Array(0..<40))
        let few = FileSearch.hits("vektor", in: [n])
        XCTAssertEqual(few.map(\.page), [1, 2, 3])
        XCTAssertEqual(few.map(\.more), [0, 0, 37])
        XCTAssertEqual(FileSearch.hits("vektor", in: [n], whole: [n.id]).count, 40)
    }

    func testTrash() throws {
        let now = Date()
        var d = AppData(subjects: [s], notes: [Note(subjectID: s.id, title: "Heft", body: "a")])
        let id = d.notes[0].id
        d.trashNote(id, at: now)
        XCTAssertTrue(d.notes.isEmpty)
        d = try AppData.decode(d.encoded())
        XCTAssertEqual(d.trash.map(\.note.title), ["Heft"])
        XCTAssertEqual(d.emptyOldTrash(now: now.addingTimeInterval(29 * 86_400)), [])
        d.restoreNote(id)
        XCTAssertEqual(d.notes.map(\.id), [id])
        d.trashNote(id, at: now)
        XCTAssertEqual(d.emptyOldTrash(now: now.addingTimeInterval(31 * 86_400)), [id])
        XCTAssertTrue(d.trash.isEmpty && d.notes.isEmpty)
        // Files from before have no trash.
        XCTAssertEqual(try AppData.decode(Data(#"{"subjects":[]}"#.utf8)).trash, [])
    }

    func testGapsAreNamed() async {
        var r = await NotesSearchTutor().reply(to: "Was ist die Kettenregel?", subject: s, notes: [], deadlines: [], now: Date())
        r.explainGaps(unread: 0, allSwitchedOff: true, subject: s)
        XCTAssertTrue(r.text.hasPrefix("Alle Dateien in Mathe sind für den Assistenten gesperrt."), r.text)
        var n = await NotesSearchTutor().reply(to: "Was ist die Kettenregel?", subject: s, notes: [Note(subjectID: s.id, title: "Scan", body: "")], deadlines: [], now: Date())
        n.explainGaps(unread: 34, allSwitchedOff: false, subject: s)
        XCTAssertTrue(n.text.hasSuffix("(34 Seiten werden noch gelesen. Frag gleich noch einmal, dann zählt das mit.)"), n.text)
    }

    func testMovePage() {
        var b = Notebook(pages: (0..<4).map { NotebookPage(handwriting: "\($0)") })
        b.movePage(b.pages[2].id, by: -1)
        XCTAssertEqual(b.pages.map(\.handwriting), ["0", "2", "1", "3"])
        b.movePage(b.pages[0].id, by: 99)
        XCTAssertEqual(b.pages.map(\.handwriting), ["2", "1", "3", "0"])
    }
}
