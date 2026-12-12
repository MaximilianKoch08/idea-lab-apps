import XCTest
@testable import FaecherCore

final class NoteImportTests: XCTestCase {
    func testHyphenationAndWhitespace() {
        let r = TextCleanup.clean(pages: ["Die   Ablei-\ntung einer\tFunktion\n\n\nGauß-\nVerfahren"])
        XCTAssertEqual(r.text, "Die Ableitung einer Funktion\nGauß-\nVerfahren")
        XCTAssertEqual(r.pageStarts, [0])
    }

    func testPageNumberLinesAreDropped() {
        let r = TextCleanup.clean(pages: ["Kettenregel\n12\n- 3 -\nSeite 4 von 12\nS. 5\n2 / 9\nIn 3 Schritten lösen"])
        XCTAssertEqual(r.text, "Kettenregel\nIn 3 Schritten lösen")
    }

    func testRepeatedHeadersAndFootersAreDropped() {
        let words = ["Grenzwert", "Ableitung", "Integral", "Kurve"]
        let pages = (1...4).map { "Analysis Q1 – Herr Albrecht\n\(words[$0 - 1]) erklärt\nFolie \($0) von 4" }
        let r = TextCleanup.clean(pages: pages)
        XCTAssertEqual(r.text.components(separatedBy: "\n"), words.map { "\($0) erklärt" })
        XCTAssertEqual(r.pageStarts, [0, 1, 2, 3])
    }

    func testTwoPagesKeepTheirHeaders() {
        let r = TextCleanup.clean(pages: ["Kopf\nA", "Kopf\nB"])
        XCTAssertEqual(r.text, "Kopf\nA\nKopf\nB")
        XCTAssertEqual(r.pageStarts, [0, 2])
    }

    func testPageMapAndEditing() {
        var n = Note(subjectID: UUID(), title: "Folien", body: "a\nb\nc\nd", source: .pdf, pageCount: 3, pageStarts: [0, 1, 1])
        XCTAssertEqual(n.page(forLine: 0), 1)
        XCTAssertEqual(n.page(forLine: 1), 3) // page 2 was empty
        XCTAssertEqual(n.page(forLine: 3), 3)
        let old = n.body
        n.body = "a\nB\nc\nd"
        n.keepPageMapIfLinesUnchanged(from: old)
        XCTAssertNotNil(n.pageStarts)
        n.body = "a\nc\nd"
        n.keepPageMapIfLinesUnchanged(from: old)
        XCTAssertNil(n.pageStarts)
        XCTAssertNil(n.page(forLine: 0))
    }

    func testOldNotesStillDecode() throws {
        let json = #"{"id":"0D3E2A57-7F6B-4C2E-9F4B-2B7A1F7F7F01","subjectID":"0D3E2A57-7F6B-4C2E-9F4B-2B7A1F7F7F02","title":"t","body":"b","addedAt":0}"#
        let n = try JSONDecoder().decode(Note.self, from: Data(json.utf8))
        XCTAssertNil(n.source)
        XCTAssertNil(n.pageStarts)
    }

    func testTutorCitesThePage() async {
        let ma = Subject(name: "Mathe LK")
        let pages = [
            "Analysis Q1\nGrenzwerte und Folgen im Überblick",
            "Analysis Q1\nDie Kettenregel: äußere Ableitung mal innere Ablei-\ntung",
            "Analysis Q1\nDie Produktregel für zwei Faktoren",
        ]
        let r = TextCleanup.clean(pages: pages)
        let note = Note(subjectID: ma.id, title: "Folien Analysis", body: r.text, source: .pdf, pageCount: 3, pageStarts: r.pageStarts)
        let reply = await NotesSearchTutor().reply(to: "Wie geht die Kettenregel?", subject: ma, notes: [note], deadlines: [], now: Date())
        XCTAssertTrue(reply.text.contains("innere Ableitung"))
        XCTAssertEqual(reply.sources.first, "Folien Analysis, S. 2")
    }

    func testDeepLink() {
        let id = UUID()
        let url = DeepLink.deadline(id)
        XCTAssertEqual(url.absoluteString, "faecher://termin/\(id.uuidString)")
        XCTAssertEqual(DeepLink.deadlineID(from: url), id)
        XCTAssertNil(DeepLink.deadlineID(from: URL(string: "faecher://fach/\(id.uuidString)")!))
        XCTAssertNil(DeepLink.deadlineID(from: URL(string: "https://termin/\(id.uuidString)")!))
        XCTAssertNil(DeepLink.deadlineID(from: URL(string: "faecher://termin/kaputt")!))
    }
}
