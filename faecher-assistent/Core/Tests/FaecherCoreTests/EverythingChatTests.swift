import XCTest
@testable import FaecherCore

/// Questions as students ask them, against the chat over all subjects.
final class EverythingChatTests: XCTestCase {
    private let cal = Schedule.germanCalendar()
    /// Thursday, 10 Dec 2026, 16:20.
    private lazy var now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 16, minute: 20))!
    private let ma = Subject(name: "Mathe LK"), de = Subject(name: "Deutsch"), en = Subject(name: "Englisch"), bio = Subject(name: "Biologie"), ge = Subject(name: "Geschichte")
    private let an1 = Subject(name: "Analysis 1"), an2 = Subject(name: "Analysis 2"), tm = Subject(name: "Technische Mechanik", aliases: ["TM"]), ti = Subject(name: "Technische Informatik"),
                hm = Subject(name: "Höhere Mathematik 2"), la = Subject(name: "Lineare Algebra")

    private func due(_ s: Subject, _ kind: DeadlineKind, _ title: String, _ days: Double, done: Bool = false) -> Deadline {
        var d = Deadline(subjectID: s.id, title: title, kind: kind, due: now.addingTimeInterval(days * 86_400 - 3600))
        d.done = done
        return d
    }

    private lazy var school: [Deadline] = [
        due(bio, .abgabe, "Protokoll Katalase", 0.2), due(ma, .hausaufgabe, "Blatt 7", 0.7), due(de, .referat, "Referat Effi Briest", 4), due(ma, .klausur, "Ableitungen", 5),
        due(en, .klausur, "Klausur Englisch", 12), due(ge, .test, "Weimar", 40), due(de, .hausaufgabe, "Kapitel 3", -2),
    ]
    private lazy var notes: [Note] = [
        Note(subjectID: ma.id, title: "Kettenregel", body: "Die Kettenregel ist äußere mal innere Ableitung."),
        Note(subjectID: ma.id, title: "Klausurstoff", body: "Klausurstoff: Ableitungsregeln und Tangentengleichung."),
        Note(subjectID: de.id, title: "Effi Briest", body: "Effi Briest heiratet mit siebzehn den Baron von Innstetten."),
        Note(subjectID: ge.id, title: "Weimar", body: "Die Weimarer Republik in Deutschland begann 1918.\nDeutsch wurde als Amtssprache festgelegt."),
        Note(subjectID: bio.id, title: "Enzyme", body: "Enzyme senken die Aktivierungsenergie einer Reaktion."),
    ]

    private func ask(_ q: String, after before: String? = nil, _ subjects: [Subject]? = nil, _ deadlines: [Deadline]? = nil) async -> TutorReply {
        await EverythingChat.reply(to: q, previousQuestion: before, tutor: NotesSearchTutor(previousQuestion: before), subjects: subjects ?? [ma, de, en, bio, ge],
                                   notes: notes, deadlines: deadlines ?? school, now: now)
    }

    private func check(_ q: String, after before: String? = nil, _ subjects: [Subject]? = nil, _ deadlines: [Deadline]? = nil, has: [String] = [], hasNot: [String] = [], line: UInt = #line) async {
        let r = await ask(q, after: before, subjects, deadlines)
        for h in has { XCTAssertTrue(r.text.contains(h), "\(q) → \(r.text)", line: line) }
        for h in hasNot { XCTAssertFalse(r.text.contains(h), "\(q) → \(r.text)", line: line) }
    }

    func testUniversitySubjects() async {
        let subjects = [an1, an2, tm, ti, hm, la]
        let exams = [due(an1, .klausur, "Eins", 5), due(an2, .klausur, "Zwei", 9), due(ti, .klausur, "Info", 3), due(tm, .klausur, "Statik", 20), due(hm, .klausur, "Reihen", 25)]
        for (q, title) in [("Wann ist die Klausur in Analysis 2?", "Zwei"), ("Wann ist die Klausur in Analysis I?", "Eins"), ("Wann ist die Klausur in Technische Mechanik?", "Statik"),
                           ("Wann ist die Klausur in Technischer Mechanik?", "Statik"), ("Wann ist die TM Klausur?", "Statik"), ("wann ist die tm klausur", "Statik"), ("Wann ist die TM-Klausur?", "Statik"),
                           ("Wann ist die Klausur in Mechanik?", "Statik"), ("Wann ist die Klausur in Höherer Mathematik?", "Reihen"), ("Wann ist die Matheklausur?", "Reihen"),
                           ("Wann ist die Klausur in Informatik?", "Info")] {
            await check(q, subjects, exams, has: ["„\(title)“"])
            let r = await ask(q, subjects, exams)
            XCTAssertEqual(r.text.components(separatedBy: "„").count, 2, "\(q) → \(r.text)")
        }
        await check("Wann ist die Klausur in Analysis?", subjects, exams, has: ["Eins", "Zwei"])
        await check("Wann ist die Klausur in Analysis 3?", subjects, exams, has: ["Zu „Analysis“ finde ich keinen Termin", "Als Nächstes überhaupt"])
        XCTAssertTrue(SubjectNames.hits(in: "Was gilt für lineare Gleichungssysteme?", subjects: subjects).isEmpty)
    }

    func testASubjectThatIsNotThere() async {
        await check("Wann ist die Chemieklausur?", has: ["Zu „Chemie“ finde ich keinen Termin.", "Als Nächstes überhaupt"])
        await check("Wann ist der Physiktest?", has: ["Zu „Physik“ finde ich keinen Termin. Als Nächstes überhaupt: Test „Weimar“"])
        await check("Wann ist die Matheabgabe?", has: ["In Mathe LK ist gerade keine Abgabe eingetragen."])
        await check("Klausur in Kunst?", has: ["Zu „Kunst“ finde ich keinen Termin."])
        await check("Wann ist die Klausur bei Herrn Albrecht?", has: ["finde ich keinen Termin"])
        await check("Wann ist das Referat zu Effi Briest?", has: ["Referat Effi Briest", "(Deutsch)"], hasNot: ["finde ich"])
        await check("Wann ist endlich die nächste Klausur?", has: ["Ableitungen"], hasNot: ["finde ich"])
    }

    func testTimes() async {
        await check("Was steht heute an?", has: ["Heute:", "Katalase", "Außerdem überfällig: Kapitel 3"], hasNot: ["Blatt 7", "Effi"])
        await check("Was steht morgen an?", has: ["Morgen:", "Blatt 7"], hasNot: ["Katalase", "überfällig"])
        await check("Was steht diese Woche an?", has: ["Diese Woche:", "Katalase", "Blatt 7"], hasNot: ["Effi", "Ableitungen"])
        await check("Was steht nächste Woche an?", has: ["Nächste Woche:", "Effi", "Ableitungen"], hasNot: ["Katalase", "Englisch"])
        await check("Was steht im Januar an?", has: ["Im Januar:", "Weimar"], hasNot: ["Ableitungen"])
        await check("Welche Klausuren stehen im Januar an?", has: ["Im Januar steht keine Klausur an."])
        await check("Was ist am Dienstag?", has: ["Am Dienstag:", "Ableitungen"])
        await check("Was muss ich bis Dienstag machen?", has: ["Bis Dienstag:", "Katalase", "Effi", "Ableitungen"], hasNot: ["Englisch"])
        await check("Schreiben wir morgen Mathe?", has: ["Morgen steht in Mathe LK keine Klausur und kein Test an.", "Danach: Klausur „Ableitungen“"])
        await check("Habe ich morgen einen Test?", has: ["Morgen steht kein Test an.", "Danach", "Weimar"])
    }

    func testWhatIsToDo() async {
        await check("Was ist morgen fällig?", has: ["Blatt 7"], hasNot: ["Katalase"])
        await check("Welche Hausaufgaben habe ich auf?", has: ["Blatt 7", "Außerdem überfällig: Kapitel 3"])
        await check("Was habe ich in Mathe auf?", has: ["Blatt 7"])
        await check("Welche Hausaufgaben sind für Mathe auf?", has: ["Blatt 7"])
        await check("Was muss ich morgen abgeben?", has: ["Blatt 7"])
        await check("Was steht an diese Woche?", has: ["Katalase"])
        await check("Was steht diese Woche an in Mathe?", has: ["Diese Woche in Mathe LK:", "Blatt 7"], hasNot: ["Katalase"])
        await check("Welche Klausuren habe ich noch?", has: ["Ableitungen", "Englisch"])
        await check("Wie viele Klausuren habe ich noch?", has: ["Ableitungen", "Englisch"])
        await check("Wann schreibe ich Mathe?", has: ["Ableitungen"], hasNot: ["Blatt 7"])
        await check("Was ist überfällig?", has: ["Überfällig ist:", "Kapitel 3"])
        await check("Klausuren in Deutsch und Englisch?", has: ["Klausur Englisch"])
        await check("Wann ist die Klausur in Deutsch und in Englisch?", has: ["In Deutsch ist gerade keine Klausur eingetragen", "„Klausur Englisch“"])
    }

    func testKnowledgeStaysKnowledge() async {
        await check("Wann war der Erste Weltkrieg?", has: ["Dazu steht nichts in deinen 5 Dateien."])
        await check("Wann wurde Goethe geboren?", has: ["Dazu steht nichts in deinen 5 Dateien."])
        await check("Wann begann die Weimarer Republik?", has: ["1918"])
        await check("Wann wurde Deutsch Amtssprache?", has: ["Amtssprache festgelegt"])
        await check("Wann benutzt man die Kettenregel?", has: ["äußere mal innere"])
        await check("Was kommt in der Matheklausur dran?", has: ["Klausurstoff"])
        await check("Was kommt in der Klausur in Mathe dran?", has: ["Klausurstoff"])
        await check("Was steht an der Tafel?", has: ["Dazu steht nichts"])
        await check("Was passiert in der Geschichte von Effi Briest?", has: ["Innstetten"])
        await check("Was ist ein Referat?", hasNot: ["14.12."])
        await check("Wie schreiben wir eine Gedichtanalyse?", hasNot: ["Ableitungen"])
        XCTAssertEqual(DateQuestion.classify("Wie löse ich die Hausaufgabe?"), .content)
        XCTAssertEqual(DateQuestion.classify("Wie bereite ich mich auf die nächste Klausur vor?"), .content)
    }

    func testTheNamedSubjectComesFirst() async {
        let german = await ask("Was ist wichtig in Deutsch?")
        XCTAssertEqual(german.refs.map(\.note), [notes[2].id], german.text)
        XCTAssertTrue(german.text.hasPrefix("In Deutsch liegt 1 Datei."), german.text)
        await check("Was haben wir zuletzt in GE gemacht?", has: ["In Geschichte liegt 1 Datei."])
        await check("Was sind Enzyme in Mathe?", has: ["In Mathe LK steht dazu nichts, aber in anderen Fächern:", "Aktivierungsenergie"])
        await check("Was sind Enzyme in Englisch?", has: ["Zu Englisch gibt es keine Datei", "Aktivierungsenergie"])
        await check("Was macht ein Enzym in Bio?", has: ["Aktivierungsenergie"], hasNot: ["anderen"])
    }

    func testFollowUps() async {
        await check("Und in Englisch?", after: "Wann ist die Matheklausur?", has: ["„Klausur Englisch“"], hasNot: ["Ableitungen"])
        await check("Und morgen?", after: "Was steht heute an?", has: ["Morgen:", "Blatt 7"])
        await check("Und in Mathe?", after: "Was steht morgen an?", has: ["Morgen in Mathe LK:", "Blatt 7"])
        await check("Und in Chemie?", after: "Wann ist die Matheklausur?", has: ["Zu „Chemie“ finde ich keinen Termin."])
        await check("Und wen heiratet sie?", after: "Was passiert in Deutsch bei Effi Briest?", has: ["Innstetten"])
        let id = UUID()
        let chat = ["Wann ist die Matheklausur?", "Und in Englisch?"].enumerated().map { ChatMessage(subjectID: id, role: .student, text: $1, at: now.addingTimeInterval(Double($0) - 90_000)) }
        XCTAssertEqual(FollowUp.context(for: "Und in Bio?", in: chat, now: now), "Wann ist die Matheklausur?")
    }

    func testTheNameIsNotSearchedFor() {
        func without(_ q: String) -> String { SubjectNames.without(SubjectNames.hits(in: q, subjects: [ma, de, bio, tm]).filter(\.isClear), q) }
        XCTAssertEqual(without("Was ist wichtig in Deutsch?"), "Was ist wichtig?")
        XCTAssertEqual(without("Was kommt in der Matheklausur dran?"), "Was kommt in der Klausur dran?")
        XCTAssertEqual(without("Was ist wichtig für Mathe und für Bio?"), "Was ist wichtig?")
        XCTAssertEqual(without("Was ist ein Kräftepaar in Technischer Mechanik?"), "Was ist ein Kräftepaar?")
    }
}
