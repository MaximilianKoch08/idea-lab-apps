import XCTest
@testable import FaecherCore

final class AnswerNoteTests: XCTestCase {
    private let cal = Schedule.germanCalendar(timeZone: TimeZone(identifier: "Europe/Berlin")!)
    private var at: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 16))! }
    private let subject = UUID(), file = UUID()

    private func cloud(_ text: String) -> ChatMessage {
        ChatMessage(subjectID: subject, role: .tutor, text: text, sources: ["[1] Heft Analysis, S. 1"], at: at, origin: .cloud, refs: [SourceRef(note: file, page: 1)], model: "Claude Sonnet 5.6")
    }
    private func marked(_ n: Note, _ style: TextStyle) -> [String] {
        (n.format?.spans ?? []).filter { $0.style == style }.map { (n.body as NSString).substring(with: NSRange(location: $0.start, length: $0.length)) }
    }

    func testNewNote() {
        let n = AnswerNote.note(cloud("**Gesucht** ist 𝑥 [1].\n- **Ansatz:** t(x)\n2 ** 3"), question: " Was ist  die Tangente? ", subject: subject, now: at, calendar: cal)
        XCTAssertEqual(n.title, "Was ist die Tangente?")
        XCTAssertEqual(n.body, "Vom Assistenten (Claude Sonnet 5.6), 10.12.2026. Kann Fehler enthalten.\n\nGesucht ist 𝑥 [1].\n• Ansatz: t(x)\n2 ** 3\n\nQuelle\n[1] Heft Analysis, S. 1")
        XCTAssertEqual(marked(n, .bold), ["Gesucht", "Ansatz:", "Quelle"])
        XCTAssertEqual(marked(n, .italic), ["Vom Assistenten (Claude Sonnet 5.6), 10.12.2026. Kann Fehler enthalten."])
        XCTAssertTrue(n.isReadByAssistant)
        XCTAssertTrue(AnswerNote.canTake(n))
    }

    func testBelowAnotherNote() {
        var n = Note(subjectID: subject, title: "Mathe", body: "Grüße 🙂 fett\n\n", format: TextFormat(spans: [TextSpan(.bold, start: 9, length: 4)]))
        let m = ChatMessage(subjectID: subject, role: .tutor, text: "Aus deinen Dateien:\n• 2 ** 3 ** 4", sources: ["Kettenregel", "Enzyme"], at: at, origin: .notes)
        AnswerNote.append(m, question: "Wie geht das?", subjects: ["", "Bio LK"], to: &n, calendar: cal)
        XCTAssertEqual(n.body, "Grüße 🙂 fett\n\nWie geht das?\nVom Assistenten in deinen Dateien gefunden, 10.12.2026.\n\nAus deinen Dateien:\n• 2 ** 3 ** 4\n\nQuellen\n• Kettenregel\n• Enzyme · Bio LK")
        XCTAssertEqual(marked(n, .bold), ["fett", "Quellen"])
        XCTAssertEqual(marked(n, .heading), ["Wie geht das?"])
        XCTAssertEqual(n.title, "Mathe")
    }

    func testWhatCanBeKept() {
        XCTAssertTrue(AnswerNote.isWorthKeeping(cloud("x")))
        XCTAssertFalse(AnswerNote.isWorthKeeping(ChatMessage(subjectID: subject, role: .tutor, text: "Am Montag.", origin: .notes)))
        XCTAssertFalse(AnswerNote.isWorthKeeping(ChatMessage(subjectID: subject, role: .student, text: "Frage", sources: ["x"])))
        var scan = Note(subjectID: subject, title: "", body: "", source: .scan)
        XCTAssertFalse(AnswerNote.canTake(scan))
        scan.source = nil
        XCTAssertTrue(AnswerNote.canTake(scan))
    }

    func testQuestionOfTheSameChat() {
        let chat = UUID(), m = ChatMessage(subjectID: subject, chat: chat, role: .tutor, text: "A", at: at)
        let all = [ChatMessage(subjectID: subject, chat: chat, role: .student, text: "alt", at: at.addingTimeInterval(-9)), ChatMessage(subjectID: subject, chat: chat, role: .student, text: "neu", at: at.addingTimeInterval(-3)),
                   ChatMessage(subjectID: subject, chat: UUID(), role: .student, text: "anderer", at: at.addingTimeInterval(-1)), ChatMessage(subjectID: subject, chat: chat, role: .student, text: "danach", at: at.addingTimeInterval(5)), m]
        XCTAssertEqual(AnswerNote.question(for: m, in: all), "neu")
        XCTAssertEqual(AnswerNote.title(""), "Antwort des Assistenten")
        XCTAssertEqual(AnswerNote.title(String(repeating: "a", count: 200)).count, 70)
    }

    func testFromALockedFile() {
        var n = Note(id: file, subjectID: subject, title: "Heft", body: "")
        XCTAssertFalse(AnswerNote.isFromLocked(cloud("x"), notes: [n]))
        n.readByAssistant = false
        XCTAssertTrue(AnswerNote.isFromLocked(cloud("x"), notes: [n]))
        XCTAssertFalse(AnswerNote.note(cloud("x"), question: "", subject: subject, isLocked: true, now: at, calendar: cal).isReadByAssistant)
    }
}
