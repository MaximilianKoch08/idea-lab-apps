import XCTest
@testable import FaecherCore

final class ScheduleTests: XCTestCase {
    let berlin = TimeZone(identifier: "Europe/Berlin")!
    lazy var schedule = Schedule(calendar: Schedule.germanCalendar(timeZone: berlin))

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date {
        schedule.calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    func deadline(_ due: Date, allDay: Bool = false, done: Bool = false) -> Deadline {
        Deadline(subjectID: nil, title: "x", kind: .abgabe, due: due, allDay: allDay, done: done)
    }

    // Friday 11 Dec 2026, noon.
    var now: Date { date(2026, 12, 11) }

    func testBuckets() {
        XCTAssertEqual(schedule.bucket(for: deadline(date(2026, 12, 11, 8)), now: now), .overdue)
        XCTAssertEqual(schedule.bucket(for: deadline(date(2026, 12, 11, 23, 59)), now: now), .today)
        XCTAssertEqual(schedule.bucket(for: deadline(date(2026, 12, 12, 9)), now: now), .tomorrow)
        XCTAssertEqual(schedule.bucket(for: deadline(date(2026, 12, 13, 9)), now: now), .thisWeek) // Sunday
        XCTAssertEqual(schedule.bucket(for: deadline(date(2026, 12, 14, 9)), now: now), .nextWeek) // Monday
        XCTAssertEqual(schedule.bucket(for: deadline(date(2026, 12, 20, 22)), now: now), .nextWeek)
        XCTAssertEqual(schedule.bucket(for: deadline(date(2026, 12, 21, 8)), now: now), .later)
    }

    func testAllDayIsNotOverdueOnItsDay() {
        let d = deadline(date(2026, 12, 11, 0), allDay: true)
        XCTAssertFalse(schedule.isOverdue(d, now: now))
        XCTAssertEqual(schedule.bucket(for: d, now: now), .today)
        XCTAssertTrue(schedule.isOverdue(d, now: date(2026, 12, 12, 0, 1)))
    }

    func testDoneIsNeverOverdueAndHiddenFromGroups() {
        let d = deadline(date(2026, 12, 1), done: true)
        XCTAssertFalse(schedule.isOverdue(d, now: now))
        XCTAssertTrue(schedule.grouped([d], now: now).isEmpty)
    }

    func testGroupedOrder() {
        let items = [deadline(date(2026, 12, 25)), deadline(date(2026, 12, 12)), deadline(date(2026, 12, 10))]
        let g = schedule.grouped(items, now: now)
        XCTAssertEqual(g.map(\.0), [.overdue, .tomorrow, .later])
    }

    func testRelativeLabels() {
        XCTAssertEqual(schedule.relativeLabel(for: date(2026, 12, 11, 23), now: now), "heute")
        XCTAssertEqual(schedule.relativeLabel(for: date(2026, 12, 12, 1), now: now), "morgen")
        XCTAssertEqual(schedule.relativeLabel(for: date(2026, 12, 13), now: now), "übermorgen")
        XCTAssertEqual(schedule.relativeLabel(for: date(2026, 12, 16), now: now), "in 5 Tagen")
        XCTAssertEqual(schedule.relativeLabel(for: date(2027, 1, 8), now: now), "in 4 Wochen")
        XCTAssertEqual(schedule.relativeLabel(for: date(2026, 12, 10), now: now), "gestern")
        XCTAssertEqual(schedule.relativeLabel(for: date(2026, 12, 7), now: now), "seit 4 Tagen")
    }

    func testShortDate() {
        XCTAssertEqual(schedule.shortDate(deadline(date(2026, 12, 14, 7, 45))), "Mo 14.12. · 07:45")
        XCTAssertEqual(schedule.shortDate(deadline(date(2026, 12, 14, 0), allDay: true)), "Mo 14.12.")
    }
}

final class CalendarImportTests: XCTestCase {
    let berlin = TimeZone(identifier: "Europe/Berlin")!

    let moodle = """
    BEGIN:VCALENDAR\r
    VERSION:2.0\r
    PRODID:-//Moodle Pty Ltd//NONSGML Moodle Version 2024100700//EN\r
    BEGIN:VEVENT\r
    UID:4411@moodle.example.de\r
    SUMMARY:Essay "The American Dream" ist fällig\r
    DESCRIPTION:Bitte als PDF hochladen\\, max. 900 Wörter.\\nViel Erfolg!\r
    CATEGORIES:Englisch Q2\r
    DTSTART:20261214T225900Z\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:4420@moodle.example.de\r
    SUMMARY:Abgabe Übungsblatt 8 (Mathematik LK)\r
    DTSTART;TZID=Europe/Berlin:20261215T074500\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:4400@moodle.example.de\r
    SUMMARY:Alte Abgabe Physik\r
    DTSTART:20261201T100000Z\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:4433@moodle.example.de\r
    SUMMARY:Quellenanalyse Weimarer Verf\r
     assung (Geschichte)\r
    DTSTART;VALUE=DATE:20261218\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:4434@moodle.example.de\r
    SUMMARY:Elternsprechtag\r
    DTSTART;VALUE=DATE:20261217\r
    END:VEVENT\r
    END:VCALENDAR\r
    """

    func testParsesMoodleExport() {
        let events = ICSParser.parse(moodle, defaultTimeZone: berlin)
        XCTAssertEqual(events.count, 5)
        XCTAssertEqual(events[0].summary, "Essay \"The American Dream\" ist fällig")
        XCTAssertEqual(events[0].description, "Bitte als PDF hochladen, max. 900 Wörter.\nViel Erfolg!")
        XCTAssertEqual(events[0].categories, ["Englisch Q2"])
        XCTAssertEqual(events[0].start, Date(timeIntervalSince1970: 1_797_289_140)) // 2026-12-14T22:59:00Z
        XCTAssertFalse(events[0].allDay)
        // 07:45 Berlin (CET, UTC+1) = 06:45 UTC
        XCTAssertEqual(events[1].start, Date(timeIntervalSince1970: 1_797_317_100))
        XCTAssertEqual(events[3].summary, "Quellenanalyse Weimarer Verfassung (Geschichte)")
        XCTAssertTrue(events[3].allDay)
    }

    func testSkipsEventsWithoutDateOrTitle() {
        let ics = "BEGIN:VEVENT\nSUMMARY:Ohne Datum\nEND:VEVENT\nBEGIN:VEVENT\nDTSTART:20261214T080000Z\nEND:VEVENT"
        XCTAssertTrue(ICSParser.parse(ics).isEmpty)
    }

    func testMergeMatchesSubjectsSkipsPastAndDedupes() {
        let cal = Schedule.germanCalendar(timeZone: berlin)
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
        let ma = Subject(name: "Mathe LK")
        let en = Subject(name: "Englisch")
        let ge = Subject(name: "Geschichte")
        let ph = Subject(name: "Physik")
        let events = ICSParser.parse(moodle, defaultTimeZone: berlin)
        var deadlines: [Deadline] = []
        let r = CalendarImporter().merge(events, into: &deadlines, subjects: [ma, en, ge, ph], now: now, calendar: cal)
        XCTAssertEqual(r.added, 4)
        XCTAssertEqual(r.skippedPast, 1)
        XCTAssertEqual(r.unmatched, 1) // Elternsprechtag
        XCTAssertEqual(deadlines.first { $0.externalID == "4411@moodle.example.de" }?.subjectID, en.id)
        XCTAssertEqual(deadlines.first { $0.externalID == "4420@moodle.example.de" }?.subjectID, ma.id)
        XCTAssertEqual(deadlines.first { $0.externalID == "4420@moodle.example.de" }?.kind, .abgabe)
        XCTAssertEqual(deadlines.first { $0.externalID == "4433@moodle.example.de" }?.subjectID, ge.id)

        // Second import with a moved date updates instead of duplicating, and keeps "done".
        if let i = deadlines.firstIndex(where: { $0.externalID == "4420@moodle.example.de" }) { deadlines[i].done = true }
        let moved = moodle.replacingOccurrences(of: "20261215T074500", with: "20261216T074500")
        let r2 = CalendarImporter().merge(ICSParser.parse(moved, defaultTimeZone: berlin), into: &deadlines,
                                          subjects: [ma, en, ge, ph], now: now, calendar: cal)
        XCTAssertEqual(r2.added, 0)
        XCTAssertEqual(r2.updated, 1)
        XCTAssertEqual(deadlines.count, 4)
        XCTAssertEqual(deadlines.first { $0.externalID == "4420@moodle.example.de" }?.done, true)
        XCTAssertEqual(r2.unmatched, 1)

        // A subject the student picked for an unmatched event survives the next import and is no longer counted.
        let other = Subject(name: "Schulleben", short: "QX")
        if let i = deadlines.firstIndex(where: { $0.subjectID == nil }) { deadlines[i].subjectID = other.id }
        let r3 = CalendarImporter().merge(ICSParser.parse(moved, defaultTimeZone: berlin), into: &deadlines,
                                          subjects: [ma, en, ge, ph, other], now: now, calendar: cal)
        XCTAssertEqual(r3.unmatched, 0)
        XCTAssertTrue(deadlines.contains { $0.subjectID == other.id })
    }

    func testMatchPrefersLongestKeywordAndWholeWords() {
        let bio = Subject(name: "Biologie")
        let ma = Subject(name: "Mathe")
        let e1 = CalendarEvent(uid: nil, summary: "Klausur Bio", description: "", categories: [], start: Date(), allDay: false)
        XCTAssertEqual(CalendarImporter().match(e1, subjects: [bio, ma])?.id, bio.id)
        // "Mathematik" as a category wins over a word inside the title.
        let e2 = CalendarEvent(uid: nil, summary: "Biografie lesen", description: "", categories: ["Mathematik"], start: Date(), allDay: false)
        XCTAssertEqual(CalendarImporter().match(e2, subjects: [bio, ma])?.id, ma.id)
        // "Biografie" must not match "Bio".
        let e3 = CalendarEvent(uid: nil, summary: "Biografie lesen", description: "", categories: [], start: Date(), allDay: false)
        XCTAssertNil(CalendarImporter().match(e3, subjects: [bio, ma]))
    }

    func testKindGuess() {
        XCTAssertEqual(DeadlineKind.guess(from: "Klausur Analysis"), .klausur)
        XCTAssertEqual(DeadlineKind.guess(from: "Vokabeltest Unit 3"), .test)
        XCTAssertEqual(DeadlineKind.guess(from: "Referat Effi Briest"), .referat)
        XCTAssertEqual(DeadlineKind.guess(from: "Aufgabe 3 ist fällig"), .abgabe)
        XCTAssertEqual(DeadlineKind.guess(from: "Wandertag"), .sonstiges)
    }
}

final class TutorTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_797_850_000)

    func testAnswersFromMatchingNotesWithSources() async {
        let data = SampleData.make(now: now)
        let ma = data.subjects[0]
        let r = await NotesSearchTutor().reply(to: "Wie funktioniert die Kettenregel?", subject: ma,
                                               notes: data.notes.filter { $0.subjectID == ma.id },
                                               deadlines: [], now: now)
        XCTAssertTrue(r.text.hasPrefix("Aus deinen Dateien:"))
        XCTAssertTrue(r.text.contains("äußere Ableitung mal innere Ableitung"))
        XCTAssertEqual(r.sources.first, "Kettenregel")
    }

    func testStemmingFindsPlural() async {
        let s = Subject(name: "Biologie")
        let n = Note(subjectID: s.id, title: "Stoffwechsel", body: "Ein Enzym senkt die Aktivierungsenergie einer Reaktion.")
        let r = await NotesSearchTutor().reply(to: "Was machen Enzyme mit der Aktivierungsenergie?", subject: s, notes: [n], deadlines: [], now: now)
        XCTAssertEqual(r.sources, ["Stoffwechsel"])
    }

    func testSaysSoWhenNotesDontCoverIt() async {
        let data = SampleData.make(now: now)
        let ma = data.subjects[0]
        let r = await NotesSearchTutor().reply(to: "Was ist ein Integral?", subject: ma,
                                               notes: data.notes.filter { $0.subjectID == ma.id }, deadlines: [], now: now)
        XCTAssertTrue(r.text.hasPrefix("Dazu steht nichts"))
        XCTAssertTrue(r.sources.isEmpty)
    }

    func testEmptyNotesExplainsWhatToDo() async {
        let s = Subject(name: "Physik")
        let r = await NotesSearchTutor().reply(to: "Was ist Induktion?", subject: s, notes: [], deadlines: [], now: now)
        XCTAssertTrue(r.text.contains("noch keine Dateien"))
    }

    func testDateQuestionUsesDeadlines() async {
        let data = SampleData.make(now: now)
        let ma = data.subjects[0]
        let r = await NotesSearchTutor().reply(to: "Wann ist die nächste Klausur?", subject: ma, notes: [],
                                               deadlines: data.deadlines.filter { $0.subjectID == ma.id }, now: now)
        XCTAssertTrue(r.text.hasPrefix("Klausur „Klausur Analysis: Ableitungen“"), r.text)
        XCTAssertTrue(r.text.contains("Tagen"), r.text)
    }

    func testContentQuestionWithKlausurSearchesNotes() async {
        let data = SampleData.make(now: now)
        let ma = data.subjects[0]
        let r = await NotesSearchTutor().reply(to: "Was ist Klausurstoff?", subject: ma,
                                               notes: data.notes.filter { $0.subjectID == ma.id },
                                               deadlines: data.deadlines.filter { $0.subjectID == ma.id }, now: now)
        XCTAssertTrue(r.text.hasPrefix("Aus deinen Dateien:"), r.text)
    }

    func testStemsOfDerivedWordsAgree() {
        XCTAssertEqual(Set(["ableitung", "ableitungen", "ableiten"].map(NotesSearchTutor.stem)).count, 1)
        XCTAssertEqual(Set(["zelle", "zellen"].map(NotesSearchTutor.stem)).count, 1)
    }

    func testBestLineFirstAndWeakOnesLeftOut() async {
        let data = SampleData.make(now: now)
        let ma = data.subjects[0]
        let r = await NotesSearchTutor().reply(to: "Welchen Fehler macht man bei der Kettenregel oft?", subject: ma,
                                               notes: data.notes.filter { $0.subjectID == ma.id && !$0.isNotebook }, deadlines: [], now: now)
        XCTAssertEqual(r.text, "Aus deinen Dateien:\n• Typischer Fehler: die innere Ableitung vergessen.")
        XCTAssertEqual(r.sources, ["Kettenregel"])
    }

    func testDateAnswerRespectsTheKind() async {
        let s = Subject(name: "Deutsch")
        func d(_ kind: DeadlineKind, _ days: Double) -> Deadline {
            Deadline(subjectID: s.id, title: "Nr. \(Int(days))", kind: kind, due: now.addingTimeInterval(days * 86400))
        }
        let all = [d(.test, 1), d(.hausaufgabe, 2), d(.klausur, 5), d(.abgabe, 9), d(.referat, 12)]
        func ask(_ q: String, _ ds: [Deadline]) async -> String {
            await NotesSearchTutor().reply(to: q, subject: s, notes: [], deadlines: ds, now: now).text
        }
        for (q, start) in [("Nächste Abgabe?", "Abgabe „Nr. 9“"), ("Wann ist die nächste Klausur?", "Klausur „Nr. 5“"),
                           ("Nächstes Referat?", "Referat „Nr. 12“"), ("Nächster Test?", "Test „Nr. 1“"),
                           ("Wann schreiben wir?", "Test „Nr. 1“"), ("Nächster Termin?", "Test „Nr. 1“"),
                           ("Wann muss ich das abgeben?", "Hausaufgabe „Nr. 2“")] {
            let r = await ask(q, all)
            XCTAssertTrue(r.hasPrefix(start), "\(q) → \(r)")
        }
        let none = await ask("Nächste Abgabe?", [d(.test, 1)])
        XCTAssertTrue(none.hasPrefix("In Deutsch ist gerade keine Abgabe eingetragen. Als Nächstes: Test „Nr. 1“"), none)
        let empty = await ask("Nächste Abgabe?", [])
        XCTAssertEqual(empty, "In Deutsch steht gerade kein Termin an.")
    }

    func testFeedRowsKnowWhatTheyOpen() {
        let data = SampleData.make(now: now)
        for item in FeedBuilder.build(data, now: now, since: data.lastSeenFeed) {
            if item.kind == .noteAdded { XCTAssertTrue(data.notes.contains { $0.id == item.noteID }) }
            else { XCTAssertTrue(data.deadlines.contains { $0.id == item.deadlineID && $0.title == item.title }) }
        }
    }

    func testDateQuestionsMatchWholeWords() {
        XCTAssertEqual(DateQuestion.classify("Wann ist die nächste Klausur?"), .dates)
        XCTAssertEqual(DateQuestion.classify("Wann muss ich das Referat abgeben?"), .dates)
        XCTAssertEqual(DateQuestion.classify("Welche Termine habe ich?"), .dates)
        XCTAssertEqual(DateQuestion.classify("Wann ist der Abgabetermin?"), .dates)
        XCTAssertEqual(DateQuestion.classify("Wann schreiben wir die Matheklausur?"), .dates)
        // Used to be answered with a date: "termin" inside "Determinante", "wann" inside "gewann".
        XCTAssertEqual(DateQuestion.classify("Was ist eine Determinante?"), .content)
        XCTAssertEqual(DateQuestion.classify("Wer gewann die Wahl 1932?"), .content)
        XCTAssertEqual(DateQuestion.classify("Wann begann die Weimarer Republik?"), .maybeDates)
    }

    func testWannQuestionAboutContentAsksTheNotesFirst() async {
        let s = Subject(name: "Geschichte")
        let n = Note(subjectID: s.id, title: "Weimarer Republik", body: "Die Weimarer Republik begann 1918 mit der Novemberrevolution.")
        let exam = Deadline(subjectID: s.id, title: "Klausur Weimar", kind: .klausur, due: now.addingTimeInterval(5 * 86400))
        let r = await NotesSearchTutor().reply(to: "Wann begann die Weimarer Republik?", subject: s, notes: [n], deadlines: [exam], now: now)
        XCTAssertTrue(r.text.contains("1918"), r.text)
        let none = await NotesSearchTutor().reply(to: "Wann ist Geschichte?", subject: s, notes: [n], deadlines: [exam], now: now)
        XCTAssertTrue(none.text.hasPrefix("Klausur „Klausur Weimar“"), none.text)
    }

    func testDeterminanteIsSearchedNotDated() async {
        let s = Subject(name: "Mathe")
        let n = Note(subjectID: s.id, title: "Lineare Algebra", body: "Die Determinante einer 2x2-Matrix ist ad - bc.")
        let exam = Deadline(subjectID: s.id, title: "Klausur LA", kind: .klausur, due: now.addingTimeInterval(86400))
        let r = await NotesSearchTutor().reply(to: "Was ist eine Determinante?", subject: s, notes: [n], deadlines: [exam], now: now)
        XCTAssertTrue(r.text.hasPrefix("Aus deinen Dateien:"), r.text)
    }

    func testSampleWeekHasNoWeekendDates() {
        let cal = Schedule.germanCalendar()
        for offset in 0..<7 {
            let data = SampleData.make(now: now.addingTimeInterval(Double(offset) * 86400), calendar: cal)
            for d in data.deadlines {
                let wd = cal.component(.weekday, from: d.due)
                XCTAssertTrue((2...6).contains(wd), "\(d.title) on weekday \(wd)")
            }
        }
    }

    func testDailyAllowance() {
        var a = DailyAllowance(limit: 2)
        XCTAssertEqual(a.remaining(now: now), 2)
        XCTAssertTrue(a.consume(now: now))
        XCTAssertTrue(a.consume(now: now))
        XCTAssertFalse(a.consume(now: now))
        XCTAssertEqual(a.remaining(now: now), 0)
        let tomorrow = now.addingTimeInterval(86400)
        XCTAssertEqual(a.remaining(now: tomorrow), 2)
        XCTAssertTrue(a.consume(now: tomorrow))
    }
}

final class FeedTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_797_850_000)

    func testFeedOrderAndContent() {
        let data = SampleData.make(now: now)
        let feed = FeedBuilder.build(data, now: now, since: data.lastSeenFeed)
        XCTAssertEqual(feed.first?.kind, .overdue)
        XCTAssertTrue(feed.first?.title.contains("American Dream") ?? false)
        XCTAssertFalse(feed.contains { $0.title.hasPrefix("Neuer Termin") })
        let kinds = feed.map(\.kind)
        XCTAssertTrue(kinds.contains(.dueSoon))
        XCTAssertTrue(kinds.contains(.imported))
        XCTAssertTrue(kinds.contains(.noteAdded))
        // Overdue before due-soon before fresh items.
        let firstFresh = kinds.firstIndex { $0 == .imported || $0 == .noteAdded }!
        XCTAssertFalse(kinds[firstFresh...].contains(.dueSoon))
    }

    func testFeedWithoutSinceShowsOnlyDates() {
        let data = SampleData.make(now: now)
        let feed = FeedBuilder.build(data, now: now, since: nil)
        XCTAssertFalse(feed.contains { $0.kind == .imported || $0.kind == .noteAdded })
    }

    func testRoundTripAndDamagedData() {
        let data = SampleData.make(now: now)
        XCTAssertEqual(try AppData.decode(data.encoded()), data)
        // A damaged file throws instead of silently becoming empty data (the store keeps a copy first).
        XCTAssertThrowsError(try AppData.decode(Data("{kaputt".utf8)))
        XCTAssertThrowsError(try AppData.decode(Data()))
    }

    func testRemoveSubjectKeepsDeadlines() {
        var data = SampleData.make(now: now)
        let ma = data.subjects[0]
        let count = data.deadlines.count
        data.removeSubject(ma.id)
        XCTAssertEqual(data.deadlines.count, count)
        XCTAssertFalse(data.notes.contains { $0.subjectID == ma.id })
        XCTAssertFalse(data.deadlines.contains { $0.subjectID == ma.id })
    }
}
