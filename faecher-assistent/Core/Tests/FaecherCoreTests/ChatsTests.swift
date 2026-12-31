import XCTest
@testable import FaecherCore

final class ChatsTests: XCTestCase {
    private let ma = Subject(name: "Mathe LK", aliases: ["Mathematik"]), de = Subject(name: "Deutsch"), bio = Subject(name: "Bio")
    private var all: [Subject] { [ma, de, bio] }
    private let now = Date(timeIntervalSince1970: 1_798_700_000)

    func testHistory() throws {
        let one = UUID(), two = UUID()
        func m(_ s: UUID, _ chat: UUID?, _ role: ChatMessage.Role, _ text: String, _ at: Double) -> ChatMessage {
            ChatMessage(subjectID: s, chat: chat, role: role, text: text, at: now.addingTimeInterval(at))
        }
        var d = AppData(subjects: all, messages: [
            m(ma.id, nil, .student, "Alte  Frage\nmit Umbruch", 0), m(ma.id, nil, .tutor, "a", 1),
            m(ma.id, one, .student, "Kettenregel?", 10), m(ma.id, one, .tutor, "b", 11), m(ma.id, one, .student, "Und dann?", 40),
            m(de.id, two, .student, "Effi?", 90), m(Subject.everything.id, UUID(), .student, "Alles?", 95),
        ])
        d = try AppData.decode(d.encoded())
        let list = Chats.conversations(of: ma.id, in: d.messages)
        XCTAssertEqual(list.map(\.title), ["Kettenregel?", "Alte Frage mit Umbruch"])
        XCTAssertEqual(list.map(\.questions), [2, 1])
        XCTAssertEqual(list.map(\.id), [one, ma.id])
        d.removeConversation(one, of: ma.id)
        XCTAssertEqual(Chats.conversations(of: ma.id, in: d.messages).count, 1)
        XCTAssertEqual(d.messages.count, 4)
        // The chat over everything stays when a subject goes.
        d.removeSubject(ma.id)
        XCTAssertEqual(Chats.conversations(of: Subject.everything.id, in: d.messages).map(\.title), ["Alles?"])
    }

    private func named(_ q: String) -> [String] { SubjectNames.hits(in: q, subjects: all).filter { DateQuestion(q, subjects: all).isAsked || $0.isClear }.map(\.subject.name) }

    func testWhichSubjectIsMeant() {
        XCTAssertEqual(named("Wann ist die nächste Matheklausur?"), ["Mathe LK"])
        XCTAssertEqual(named("Wann schreiben wir Deutsch?"), ["Deutsch"])
        XCTAssertEqual(named("Was ist wichtig in Bio?"), ["Bio"])
        XCTAssertEqual(named("Erklär mir das Optimum aus der Biologie"), [])   // found anyway, everywhere is searched
        XCTAssertEqual(named("Was steht im Mathematik Skript zu Tangenten?"), ["Mathe LK"])
        XCTAssertEqual(named("Was heißt enzyme auf Deutsch?"), [])
        XCTAssertEqual(named("Was ist die Kettenregel?"), [])
        XCTAssertEqual(named("Was ist wichtig für Mathe und für Bio?"), ["Mathe LK", "Bio"])
    }

    func testOneChatForAllSubjects() async {
        let notes = [Note(subjectID: ma.id, title: "Regeln", body: "Die Kettenregel ist äußere mal innere Ableitung."),
                     Note(subjectID: bio.id, title: "Enzyme", body: "Enzyme haben eine Regel: Schlüssel und Schloss passen zusammen.")]
        let deadlines = [Deadline(subjectID: bio.id, title: "Zellatmung", kind: .klausur, due: now.addingTimeInterval(3 * 86_400)),
                         Deadline(subjectID: ma.id, title: "Analysis", kind: .klausur, due: now.addingTimeInterval(9 * 86_400))]
        func ask(_ q: String, after before: String? = nil, only: [Subject]? = nil) async -> TutorReply {
            await EverythingChat.reply(to: q, previousQuestion: before, only: only, tutor: NotesSearchTutor(previousQuestion: before), subjects: all, notes: notes, deadlines: deadlines, now: now)
        }
        let next = await ask("Wann ist die nächste Klausur?")
        XCTAssertTrue(next.text.contains("„Zellatmung“ (Bio)"), next.text)
        let maths = await ask("Wann ist die nächste Matheklausur?")
        XCTAssertTrue(maths.text.contains("„Analysis“ (Mathe LK)"), maths.text)
        let german = await ask("Wann schreiben wir Deutsch?")
        XCTAssertEqual(german.text, "In Deutsch steht gerade kein Termin an.")
        let week = await ask("Was steht diese Woche an?")
        XCTAssertTrue(week.text.hasPrefix("Diese Woche"), week.text)
        let list = await ask("Welche Termine stehen an?")
        XCTAssertEqual(list.text.components(separatedBy: "\n").count, 3, list.text)
        XCTAssertTrue(list.text.contains("Zellatmung (Bio)") && list.text.contains("Analysis (Mathe LK)"), list.text)
        let rule = await ask("Was ist die Kettenregel?")
        XCTAssertEqual(rule.refs.map(\.note), [notes[0].id])
        XCTAssertEqual(rule.read?.allFiles, 2)
        let onlyBio = await ask("Welche Regel gilt in Bio?")
        XCTAssertEqual(onlyBio.refs.map(\.note), [notes[1].id])
        XCTAssertEqual(onlyBio.read?.allFiles, 1)
        // Named the wrong subject: the others are looked at too.
        let elsewhere = await ask("Was ist die Kettenregel in Bio?")
        XCTAssertEqual(elsewhere.refs.map(\.note), [notes[0].id])
        let picked = await ask("Was ist die Kettenregel?", only: [bio])
        XCTAssertTrue(picked.refs.allSatisfy { $0.note == notes[1].id })
        let further = await ask("Und welche Regel ist das?", after: "Was ist wichtig in Bio?")
        XCTAssertEqual(further.refs.map(\.note), [notes[1].id])
        let nothing = await ask("Wer war Napoleon?")
        XCTAssertEqual(nothing.text, "Dazu steht nichts in deinen 2 Dateien.")
        XCTAssertFalse(GroundedPrompt.makeInstructions(subjectName: "").contains("im Fach"))
    }

    func testSorting() {
        func n(_ title: String, _ ago: Double, _ source: NoteSource = .typed, book: Notebook? = nil) -> Note {
            var n = Note(subjectID: ma.id, title: title, body: "", addedAt: now.addingTimeInterval(-ago), source: source)
            n.notebook = book
            return n
        }
        let files = [n("Blatt 10", 1, .notebook, book: Notebook(pages: [NotebookPage(pdfPage: 0)])), n("blatt 2", 5, .notebook, book: Notebook(pages: [NotebookPage(pdfPage: 0)])),
                     n("Übersicht", 2), n("Heft", 9, .notebook, book: Notebook(pages: [NotebookPage()])), n("Folien", 3, .file), n("Tafel", 4, .photo, book: Notebook(pages: [NotebookPage(pdfPage: 0)])), n("", 6)]
        XCTAssertEqual(FileSort.date.sections(files)[0].notes.map(\.title), ["Blatt 10", "Übersicht", "Folien", "Tafel", "blatt 2", "", "Heft"])
        XCTAssertEqual(FileSort.name.sections(files)[0].notes.map(\.title), ["blatt 2", "Blatt 10", "Folien", "Heft", "", "Tafel", "Übersicht"])
        let kinds = FileSort.kind.sections(files)
        XCTAssertEqual(kinds.map(\.title), ["Hefte", "PDFs, Fotos und Scans", "Notizen", "Word, PowerPoint und andere"])
        XCTAssertEqual(kinds.map { $0.notes.map(\.title) }, [["Heft"], ["Blatt 10", "Tafel", "blatt 2"], ["Übersicht", ""], ["Folien"]])
    }
}
