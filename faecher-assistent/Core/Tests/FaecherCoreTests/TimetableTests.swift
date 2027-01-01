import XCTest
@testable import FaecherCore

final class TimetableTests: XCTestCase {
    let cal = Schedule.germanCalendar(timeZone: TimeZone(identifier: "Europe/Berlin")!)
    let ma = Subject(name: "Mathe LK", short: "MA"), ph = Subject(name: "Physik", short: "PH")

    func date(_ d: Int, _ h: Int = 0, _ mi: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: d, hour: h, minute: mi))!
    }
    private func data() -> AppData {
        var a = AppData(subjects: [ma, ph])
        a.lessons = [Lesson(subjectID: ma.id, room: "204", weekday: 4, start: 7 * 60 + 45, end: 9 * 60 + 15),
                     Lesson(subjectID: ph.id, title: "Übung", weekday: 4, start: 9 * 60, end: 10 * 60 + 30, weeks: .odd),
                     Lesson(subjectID: nil, title: "AG", weekday: 5, start: 840, end: 900)]
        return a
    }

    func testWeekdaysAndWeeks() {
        XCTAssertEqual(Timetable.weekday(date(7), cal), 1)
        XCTAssertEqual(Timetable.weekday(date(13), cal), 7)
        XCTAssertEqual(Timetable.day(date(10), in: data(), calendar: cal).blocks.map(\.title), ["Mathe LK", "Physik · Übung"])
        XCTAssertEqual(Timetable.day(date(17), in: data(), calendar: cal).blocks.map(\.title), ["Mathe LK"])
        XCTAssertEqual(Timetable.day(date(11), in: data(), calendar: cal).blocks.map(\.title), ["AG"])
        // 31 Dec 2026 is in week 53, 7 Jan 2027 in week 1: both odd, but every other week stays every other week.
        XCTAssertEqual([date(31), date(7, month: 1, year: 2027)].map { Timetable.week($0, cal) }, [53, 1])
        XCTAssertEqual(Timetable.next(data().lessons[1], from: date(11), count: 3, calendar: cal).map { Timetable.dayNumber($0, cal) }, [20261224, 20270107, 20270121])
    }

    func testSkippedOnOneDayOnly() {
        var a = data()
        a.lessons[0].skipped = [20261210]
        XCTAssertTrue(Timetable.day(date(10), in: a, calendar: cal).blocks[0].isCancelled)
        XCTAssertFalse(Timetable.day(date(17), in: a, calendar: cal).blocks[0].isCancelled)
    }

    func testAFreeWeek() {
        var a = data()
        let week = Timetable.days(of: date(10), cal)
        a.setFree(week, true, calendar: cal)
        a.setFree(week, true, calendar: cal)
        XCTAssertEqual(a.lessons.map(\.skipped), [[20261210], [20261210], [20261211]])
        XCTAssertFalse(Timetable.day(date(17), in: a, calendar: cal).blocks[0].isCancelled)
        a.setFree([date(10)], false, calendar: cal)
        XCTAssertEqual(a.lessons.map(\.skipped), [[], [], [20261211]])
    }

    func testALimitedTimetable() {
        var a = data()
        (a.lessons[0].from, a.lessons[0].until) = (20261211, 20261217)
        XCTAssertEqual([3, 10, 17, 24].map { d in Timetable.day(date(d), in: a, calendar: cal).blocks.contains { $0.title == "Mathe LK" } }, [false, false, true, false])
    }

    func testALongExamHasItsOwnPlace() {
        var a = data()
        a.deadlines = [Deadline(subjectID: ma.id, title: "Klausur", kind: .klausur, due: date(10, 8), end: date(10, 12))]
        let d = Timetable.day(date(10), in: a, calendar: cal)
        XCTAssertTrue(d.blocks.contains { !$0.isLesson && $0.end == 12 * 60 })
        XCTAssertTrue(d.blocks.allSatisfy { $0.due.isEmpty || !$0.isLesson })
    }

    func testTheSameCalendarTwiceShowsOnce() {
        var a = AppData(subjects: [ma])
        let l = CalendarLesson(title: "MA", room: "1", start: date(10, 8), end: date(10, 9))
        var other = l
        other.feed = .second
        a.calendarLessons = [l, other]
        XCTAssertEqual(Timetable.day(date(10), in: a, calendar: cal).blocks.count, 1)
    }

    func testFilesAddToEachOther() {
        var a = AppData()
        func l(_ t: String, _ h: Int, _ f: CalendarFeed = .file) -> CalendarLesson { CalendarLesson(title: t, start: date(10, h), end: date(10, h + 1), feed: f) }
        a.takeLessons([l("A", 8), l("B", 9)], from: .file)
        a.takeLessons([l("L", 7, .second)], from: .second)
        a.takeLessons([l("B", 10), l("C", 11)], from: .file)
        XCTAssertEqual(a.calendarLessons.map { "\($0.title)\(cal.component(.hour, from: $0.start))" }, ["A8", "L7", "B10", "C11"])
        a.takeLessons([], from: .second)
        XCTAssertEqual(a.calendarLessons.count, 3)
    }

    private func ev(_ title: String, _ day: Int, _ hour: Int, _ length: Double = 1.5, rule: String? = nil, month: Int = 12) -> CalendarEvent {
        let start = date(day, hour, month: month)
        return CalendarEvent(uid: "\(title)\(day)\(hour)", summary: title, description: "", categories: [], start: start, allDay: false, end: start.addingTimeInterval(length * 3600), recurring: rule != nil, rule: rule)
    }

    func testLecturesWithNamesLikeExams() {
        for name in ["Examensrepetitorium", "Softwaretesten", "Vortragsübung", "Individuelle Betreuung", "Protestbewegungen", "Blattwerk"] { XCTAssertEqual(DeadlineKind.guess(from: name), .sonstiges, name) }
        for (name, kind) in [("Mathetest", DeadlineKind.test), ("Abschlussprüfung", .klausur), ("Midterm exam", .klausur), ("Übungsblatt 5", .abgabe), ("HA: S. 5", .hausaufgabe), ("Assignment 3 due", .abgabe)] {
            XCTAssertEqual(DeadlineKind.guess(from: name), kind, name)
        }
        // Once a week for half a year: whatever it is called, it is a lecture.
        let weekly = (0..<5).map { ev("Werkstoffprüfung VO", 2 + 7 * $0 > 30 ? 30 : 2 + 7 * $0, 10) }
        XCTAssertEqual(CalendarImporter().lessons(in: weekly, calendar: cal).count, 5)
        XCTAssertEqual(CalendarImporter().lessons(in: [ev("Klausur Mathe", 7, 8), ev("Klausur Mathe", 14, 8)], calendar: cal), [])
    }

    func testUniversityDatesThatAreNotWeekly() {
        let block = (7...11).map { ev("Blockkurs CAD", $0, 9, 3) }, lab = [ev("Praktikum", 1, 9, 8), ev("Praktikum", 8, 9, 8)]
        XCTAssertEqual(CalendarImporter().lessons(in: block + lab, calendar: cal).count, 7)
        // In the timetable's own link a single date is one too, but an exam is not.
        let second = [ev("Gastvortrag Leichtbau", 9, 18), ev("Exkursion", 10, 9), ev("Klausur Mechanik", 11, 8)]
        XCTAssertEqual(CalendarImporter().lessons(in: second, feed: .second, calendar: cal), [0, 1])
        XCTAssertEqual(CalendarImporter().lessons(in: [ev("Mathe", 7, 8), ev("Mathe", 14, 8), ev("Mathe - Vertretung", 16, 10), ev("Mathematikfest", 17, 10)], calendar: cal), [0, 1, 2])
    }

    func testASeriesThatBeganLongAgo() {
        var deadlines: [Deadline] = []
        var series = ev("Sprechstunde abgabe", 5, 9, rule: "FREQ=WEEKLY", month: 10)
        XCTAssertEqual(CalendarImporter().timetable(in: [series], subjects: [], now: date(10), calendar: cal).first { $0.start >= date(10) }?.start, date(14, 9))
        // One without a length is no lesson: then its next date counts.
        series.end = nil
        _ = CalendarImporter().merge([series], into: &deadlines, subjects: [], now: date(10), calendar: cal)
        XCTAssertEqual(deadlines.map(\.due), [date(14, 9)])
    }

    func testAnExceptionWithoutATime() {
        let t = CalendarImporter().timetable(in: ICSParser.parse("""
        BEGIN:VEVENT
        UID:s
        SUMMARY:TM
        DTSTART;TZID=Europe/Berlin:20261201T080000
        DTEND;TZID=Europe/Berlin:20261201T100000
        RRULE:FREQ=WEEKLY;COUNT=3
        EXDATE;VALUE=DATE:20261208
        END:VEVENT
        """), subjects: [], now: date(10), calendar: cal)
        XCTAssertEqual(t.map { cal.component(.day, from: $0.start) }, [1, 15])
    }

    func testCoursesFindTheirSubject() {
        let info = Subject(name: "Informatik", short: "IN"), an = Subject(name: "Analysis 2", short: "AN"), tm = Subject(name: "Technische Mechanik", short: "TE"), hm = Subject(name: "Höhere Mathematik 1", short: "HÖ")
        func match(_ t: String) -> String? { CalendarImporter().match(ev(t, 1, 8), subjects: [info, an, tm, hm])?.name }
        XCTAssertNil(match("Einführung in die Werkstoffwissenschaften"))
        XCTAssertNil(match("EINFÜHRUNG IN DIE WERKSTOFFWISSENSCHAFTEN"))
        XCTAssertNil(match("Regelung an Maschinen"))
        XCTAssertNil(match("Technische Thermodynamik"))
        XCTAssertNil(match("Höhere Mathematik 3"))
        XCTAssertNil(match("Analysis 1 VO"))
        XCTAssertEqual(match("Analysis II UE"), "Analysis 2")
        XCTAssertEqual(match("Technische Mechanik 1 (MW1234) VO"), "Technische Mechanik")
        XCTAssertEqual(match("IN Raum 3"), "Informatik")
        XCTAssertEqual(match("IN"), "Informatik")
    }

    func testNoSubjectStays() {
        var a = AppData(subjects: [ma])
        let events = [ev("Mathe AG", 7, 8), ev("Mathe AG", 14, 8)]
        func load() { a.takeLessons(CalendarImporter().timetable(in: events, subjects: a.subjects, names: a.lessonNames, now: date(10), calendar: cal), from: .first) }
        load()
        XCTAssertEqual(a.calendarLessons[0].subjectID, ma.id)
        a.assignLessons(named: "Mathe AG", to: nil)
        load()
        a.matchLessons()
        XCTAssertEqual(a.calendarLessons.map(\.subjectID), [nil, nil])
    }

    func testLectureOrExercise() {
        XCTAssertEqual(["Mathematik 1 (MA9001) VO, Standardgruppe", "TM Übung", "Zentralübung Chemie", "Physik", "Vortrag"].map(Timetable.form), ["VO", "UE", "ZÜ", "", ""])
    }

    func testAnOldTimetableLinkMoves() throws {
        var a = AppData(subjects: [ma], calendarURL: "https://nessa.webuntis.com/WebUntis/Ical.do?school=x")
        a.deadlines = [Deadline(subjectID: nil, title: "Klausur", kind: .klausur, due: date(20), source: .calendar, externalID: "1")]
        let old = String(decoding: a.encoded(), as: UTF8.self).replacingOccurrences(of: "\"schemaVersion\":\(AppData.schemaVersion)", with: "\"schemaVersion\":7")
        let new = try AppData.decode(Data(old.utf8))
        XCTAssertNil(new.calendarURL)
        XCTAssertEqual(new.secondCalendarURL, a.calendarURL)
        XCTAssertEqual(new.deadlines[0].feed, .second)
        XCTAssertEqual(try AppData.decode(a.encoded()).calendarURL, a.calendarURL, "later it stays where the student put it")
    }

    func testTimetableIsLoadedMoreOftenOnSchoolDays() {
        XCTAssertEqual(AutoRefresh.interval(timetable: true, now: date(10, 7), calendar: cal), 3600)
        XCTAssertEqual(AutoRefresh.interval(timetable: true, now: date(12, 7), calendar: cal), AutoRefresh.interval)
        XCTAssertEqual(AutoRefresh.interval(timetable: false, now: date(10, 7), calendar: cal), AutoRefresh.interval)
    }

    func testTheCalendarsOwnNameStays() {
        var a = AppData(subjects: [ma])
        a.calendarLessons = [CalendarLesson(title: "Mathematik 1 UE", subjectID: ma.id, start: date(10, 8), end: date(10, 9)), CalendarLesson(title: "ma", subjectID: ma.id, start: date(10, 10), end: date(10, 11))]
        XCTAssertEqual(Timetable.day(date(10), in: a, calendar: cal).blocks.map(\.detail), ["Mathematik 1 UE", ""])
        // On a Saturday the week shows it, empty or not.
        XCTAssertEqual(Timetable.week(of: date(12), in: a, now: date(12, 9), calendar: cal).count, 7)
        XCTAssertEqual(Timetable.week(of: date(12), in: a, now: date(20), calendar: cal).count, 5)
    }

    func testDeadlinesFindTheirPlace() {
        var a = data()
        let exam = Deadline(subjectID: ma.id, title: "Klausur Analysis", kind: .klausur, due: date(10, 7, 45))
        let late = Deadline(subjectID: ma.id, title: "Blatt 7 hochladen", kind: .abgabe, due: date(10, 23, 59))
        let whole = Deadline(subjectID: ph.id, title: "Protokoll", kind: .abgabe, due: date(10), allDay: true)
        let doctor = Deadline(subjectID: nil, title: "Zahnarzt", kind: .sonstiges, due: date(10, 15, 0), end: date(10, 16, 0))
        let moment = Deadline(subjectID: ph.id, title: "Test", kind: .test, due: date(10, 13, 0))
        a.deadlines = [late, doctor, moment, exam, whole]
        let d = Timetable.day(date(10, 12), in: a, calendar: cal)
        XCTAssertEqual(d.blocks[0].due, [exam], "the exam is in the lesson")
        XCTAssertEqual(d.wholeDay.map(\.title), ["Protokoll", "Blatt 7 hochladen"])
        XCTAssertEqual(d.blocks.first { $0.title == "Zahnarzt" }?.end, 16 * 60)
        XCTAssertEqual(d.blocks.first { $0.title == "Test" }?.end, 13 * 60 + 30)
        // A lesson that is cancelled does not carry an exam.
        a.lessons[0].skipped = [20261210]
        XCTAssertTrue(Timetable.day(date(10), in: a, calendar: cal).blocks.contains { $0.kind == .deadline(exam.id) })
    }

    func testOverlapsShareTheWidth() {
        func b(_ s: Int, _ e: Int, _ t: String) -> PlanBlock { PlanBlock(kind: .calendarLesson(t), title: t, start: s, end: e) }
        let out = Timetable.besideEachOther([b(600, 660, "c"), b(480, 570, "a"), b(540, 600, "b"), b(560, 590, "d")])
        func at(_ t: String) -> [Int] { out.first { $0.title == t }.map { [$0.column, $0.columns] } ?? [] }
        XCTAssertEqual(at("a"), [0, 3])
        XCTAssertEqual(at("b"), [1, 3])
        XCTAssertEqual(at("d"), [2, 3])
        XCTAssertEqual(at("c"), [0, 1], "touching is not overlapping")
        XCTAssertTrue(Timetable.besideEachOther([]).isEmpty)
    }

    func testWeekShowsTheWeekendOnlyWhenNeeded() {
        var a = data()
        XCTAssertEqual(Timetable.week(of: date(10), in: a, calendar: cal).map(\.date), (7...11).map { date($0) })
        a.deadlines = [Deadline(subjectID: ma.id, title: "Blatt", kind: .abgabe, due: date(13, 23, 59))]
        XCTAssertEqual(Timetable.week(of: date(10), in: a, calendar: cal).count, 7)
        XCTAssertEqual(Timetable.hours(Timetable.week(of: date(10), in: a, calendar: cal)), 7..<20)
        a.lessons.append(Lesson(subjectID: nil, title: "Chor", weekday: 1, start: 20 * 60, end: 21 * 60 + 30))
        XCTAssertEqual(Timetable.hours(Timetable.week(of: date(10), in: a, calendar: cal)), 7..<22)
    }

    func testTapStartsAfterTheLessonAbove() {
        let d = Timetable.day(date(17), in: data(), calendar: cal)
        XCTAssertEqual(Timetable.start(forTap: 9 * 60 + 25, in: d), 9 * 60 + 15)
        XCTAssertEqual(Timetable.start(forTap: 11 * 60 + 22, in: d), 11 * 60 + 15)
    }

    // MARK: Calendars

    private let untis = """
    BEGIN:VCALENDAR
    BEGIN:VEVENT
    UID:1
    SUMMARY:MA
    LOCATION:R204
    DTSTART;TZID=Europe/Berlin:20261207T074500
    DTEND;TZID=Europe/Berlin:20261207T091500
    BEGIN:VALARM
    TRIGGER:-PT15M
    DESCRIPTION:Klausur
    DURATION:PT9H
    END:VALARM
    END:VEVENT
    BEGIN:VEVENT
    UID:2
    SUMMARY:MA
    LOCATION:R204
    STATUS:CANCELLED
    DTSTART;TZID=Europe/Berlin:20261214T074500
    DTEND;TZID=Europe/Berlin:20261214T091500
    END:VEVENT
    BEGIN:VEVENT
    UID:3
    SUMMARY:MA
    LOCATION:R110
    DTSTART;TZID=Europe/Berlin:20261217T113000
    DTEND;TZID=Europe/Berlin:20261217T130000
    END:VEVENT
    BEGIN:VEVENT
    UID:4
    SUMMARY:Klausur MA
    DTSTART;TZID=Europe/Berlin:20261218T080000
    DTEND;TZID=Europe/Berlin:20261218T110000
    END:VEVENT
    END:VCALENDAR
    """

    func testTimetableFromSingleLessons() {
        let events = ICSParser.parse(untis)
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events[0].description, "")
        let t = CalendarImporter().timetable(in: events, subjects: [ma, ph], now: date(10), calendar: cal)
        XCTAssertEqual(t.map(\.room), ["R204", "R204", "R110"], "a lesson moved once belongs to it")
        XCTAssertEqual(t.map(\.isCancelled), [false, true, false])
        XCTAssertEqual(Set(t.map(\.subjectID)), [ma.id])
        var deadlines: [Deadline] = []
        let r = CalendarImporter().merge(events, into: &deadlines, subjects: [ma, ph], now: date(10), calendar: cal)
        XCTAssertEqual(r.skippedLessons, 3)
        XCTAssertEqual(deadlines.map(\.title), ["Klausur MA"])
        XCTAssertEqual(deadlines[0].end, date(18, 11))
    }

    func testSeriesWithExceptionsAndAMovedLesson() {
        let t = CalendarImporter().timetable(in: ICSParser.parse("""
        BEGIN:VEVENT
        UID:s
        SUMMARY:Technische Mechanik VO
        LOCATION:MW 2001
        DTSTART;TZID=Europe/Berlin:20261201T080000
        DTEND;TZID=Europe/Berlin:20261201T101500
        RRULE:FREQ=WEEKLY;BYDAY=TU,TH;UNTIL=20270114T225959Z
        EXDATE;TZID=Europe/Berlin:20261222T080000,20261224T080000
        EXDATE;TZID=Europe/Berlin:20261229T080000
        END:VEVENT
        BEGIN:VEVENT
        UID:s
        SUMMARY:Technische Mechanik VO
        LOCATION:Audimax
        RECURRENCE-ID;TZID=Europe/Berlin:20261203T080000
        DTSTART;TZID=Europe/Berlin:20261204T140000
        DTEND;TZID=Europe/Berlin:20261204T161500
        END:VEVENT
        """), subjects: [], now: date(10), calendar: cal)
        XCTAssertEqual(t.map { Timetable.dayNumber($0.start, cal) },
                       [20261201, 20261204, 20261208, 20261210, 20261215, 20261217, 20261231, 20270105, 20270107, 20270112, 20270114])
        XCTAssertEqual(t[1].room, "Audimax")
        XCTAssertTrue(t.allSatisfy { Timetable.minutes($0.start, cal) == ($0.room == "Audimax" ? 840 : 480) }, "the clock stays")
        XCTAssertEqual(Set(t.map(\.id)).count, t.count)
    }

    func testRulesWithNumberAndInterval() {
        func starts(_ rule: String) -> [Int] {
            Recurrence.starts(of: CalendarEvent(uid: nil, summary: "x", description: "", categories: [], start: date(2, 10), allDay: false, recurring: true, rule: rule),
                              from: date(1), to: date(31), calendar: cal).map { cal.component(.day, from: $0) }
        }
        XCTAssertEqual(starts("FREQ=WEEKLY;COUNT=3"), [2, 9, 16])
        XCTAssertEqual(starts("FREQ=WEEKLY;INTERVAL=2"), [2, 16, 30])
        XCTAssertEqual(starts("FREQ=WEEKLY;BYDAY=MO,WE;COUNT=4"), [2, 7, 9, 14])
        XCTAssertEqual(starts("FREQ=DAILY;COUNT=2"), [2, 3])
        XCTAssertEqual(starts("FREQ=MONTHLY"), [2])
    }

    func testNamesAreRememberedAndMatchedLater() {
        var a = AppData(subjects: [ma])
        let events = ICSParser.parse(untis.replacingOccurrences(of: "SUMMARY:MA", with: "SUMMARY:PHY2"))
        a.calendarLessons = CalendarImporter().timetable(in: events, subjects: a.subjects, names: a.lessonNames, now: date(10), calendar: cal)
        XCTAssertEqual(Set(a.calendarLessons.map(\.subjectID)), [nil])
        a.assignLessons(named: "PHY2", to: ma.id)
        XCTAssertEqual(Set(a.calendarLessons.map(\.subjectID)), [ma.id])
        let again = CalendarImporter().timetable(in: events, subjects: a.subjects, names: a.lessonNames, now: date(10), calendar: cal)
        XCTAssertEqual(Set(again.map(\.subjectID)), [ma.id])
        a.removeSubject(ma.id)
        XCTAssertTrue(a.lessonNames.isEmpty)
        XCTAssertEqual(Set(a.calendarLessons.map(\.subjectID)), [nil])
        a.subjects.append(Subject(name: "Physik", short: "PHY2"))
        a.matchLessons()
        XCTAssertEqual(Set(a.calendarLessons.map(\.subjectID)), [a.subjects[0].id])
    }

    func testTwoLinksDoNotRemoveEachOthersDeadlines() {
        var deadlines: [Deadline] = []
        func e(_ uid: String) -> CalendarEvent { CalendarEvent(uid: uid, summary: "Abgabe \(uid)", description: "", categories: [], start: date(20, 12), allDay: false) }
        let importer = CalendarImporter()
        _ = importer.merge([e("a")], into: &deadlines, subjects: [], now: date(10), calendar: cal, removeMissing: true, feed: .first)
        _ = importer.merge([e("b")], into: &deadlines, subjects: [], now: date(10), calendar: cal, removeMissing: true, feed: .second)
        XCTAssertEqual(deadlines.map(\.externalID), ["a", "b"])
        _ = importer.merge([e("c")], into: &deadlines, subjects: [], now: date(10), calendar: cal, removeMissing: true, feed: .second)
        XCTAssertEqual(deadlines.map(\.externalID), ["a", "c"])
    }

    func testTimetableIsSaved() throws {
        var a = data()
        a.calendarLessons = [CalendarLesson(title: "MA", start: date(10, 8), end: date(10, 9), feed: .second)]
        a.lessonNames = ["MA": ma.id]
        a.secondCalendarURL = "https://example.org/a.ics"
        XCTAssertEqual(try AppData.decode(a.encoded()), a)
        let id = ma.id
        a.removeSubject(id)
        XCTAssertEqual(a.lessons[0].title, "Mathe LK")
        a.removeSubject(ph.id)
        XCTAssertEqual(a.lessons[1].title, "Physik · Übung")
        XCTAssertFalse(a.lessons.contains { $0.subjectID == id })
    }

    func testWordsForTheModel() {
        var a = data()
        a.lessons[0].skipped = [20261210]
        let w = Timetable.words(a, from: date(10, 16), days: 2, calendar: cal)
        XCTAssertEqual(w, ["- Do 10.12. (heute): 7:45–9:15 Mathe LK (204) ENTFÄLLT, 9:00–10:30 Physik · Übung", "- Fr 11.12. (morgen): 14:00–15:00 AG"])
    }
}

final class LessonQuestionTests: XCTestCase {
    let cal = Schedule.germanCalendar()
    let ma = Subject(name: "Mathe LK", short: "MA"), ph = Subject(name: "Physik", short: "PH")
    /// Thursday, 10 Dec 2026, 16:20.
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 16, minute: 20))! }
    private func ask(_ q: String) -> String? {
        var a = AppData(subjects: [ma, ph])
        a.lessons = [Lesson(subjectID: ma.id, room: "204", weekday: 5, start: 465, end: 555), Lesson(subjectID: ph.id, room: "Ph 1", weekday: 1, start: 600, end: 690)]
        a.deadlines = [Deadline(subjectID: ma.id, title: "Klausur Analysis", kind: .klausur, due: cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 7, minute: 45))!)]
        return LessonQuestion.answer(q, in: a, now: now, calendar: cal)?.text
    }

    func testAnswersFromTheTimetable() {
        XCTAssertEqual(ask("Was habe ich morgen?"), "Fr 11.12., morgen:\n• 7:45–9:15 Mathe LK (204), Klausur Analysis")
        XCTAssertEqual(ask("Welche Fächer habe ich am Montag?"), "Mo 14.12., in 4 Tagen:\n• 10:00–11:30 Physik (Ph 1)")
        XCTAssertEqual(ask("Habe ich heute Physik?"), "Heute steht Physik nicht im Stundenplan.\n\nDas nächste Mal, Mo 14.12., in 4 Tagen:\n• 10:00–11:30 Physik (Ph 1)")
        XCTAssertEqual(ask("Wo habe ich Physik?"), "Mo 14.12., in 4 Tagen:\n• 10:00–11:30 Physik (Ph 1)")
        XCTAssertEqual(ask("Zeig mir den Stundenplan"), "Fr 11.12., morgen:\n• 7:45–9:15 Mathe LK (204), Klausur Analysis")
    }

    func testWhatIsDueBelongsToTheAnswer() {
        var a = AppData(subjects: [ma, ph])
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
        a.lessons = [Lesson(subjectID: ma.id, weekday: 5, start: 465, end: 555)]
        a.deadlines = [Deadline(subjectID: ph.id, title: "Klausur Chemie", kind: .klausur, due: at(11, 10)), Deadline(subjectID: nil, title: "Blatt 7", kind: .abgabe, due: at(11, 23, 59)),
                       Deadline(subjectID: nil, title: "Modulprüfung", kind: .klausur, due: at(12, 9)), Deadline(subjectID: nil, title: "fertig", kind: .abgabe, due: at(11, 12), done: true)]
        func ask(_ q: String) -> String? { LessonQuestion.answer(q, in: a, now: now, calendar: cal)?.text }
        XCTAssertEqual(ask("Was habe ich morgen?"), "Fr 11.12., morgen:\n• 7:45–9:15 Mathe LK\n• 10:00 Klausur Chemie\n• Fällig: Blatt 7, bis 23:59")
        XCTAssertEqual(ask("Was habe ich am Samstag?"), "Sa 12.12., übermorgen:\n• 9:00 Modulprüfung")
        XCTAssertEqual(ask("Was habe ich am Sonntag?")?.hasPrefix("Am Sonntag steht nichts an."), true)
        XCTAssertEqual(ask("Wann habe ich Mathe?"), "Fr 11.12., morgen:\n• 7:45–9:15 Mathe LK")
        XCTAssertNil(ask("Wann habe ich Physik?"), "not in the timetable: the dates answer")
    }

    func testOtherQuestionsGoOn() {
        for q in ["Was haben wir heute gemacht?", "Was habe ich heute gelernt?", "Wann ist die nächste Klausur?", "Was haben wir im Unterricht gemacht?", "Wie geht die Kettenregel?", "Was habe ich morgen in Mathe auf?", "Was ist ein Raum?",
                  "Habe ich morgen einen Test?", "Was kommt morgen im Unterricht dran?"] { XCTAssertNil(ask(q), q) }
        XCTAssertNil(LessonQuestion.answer("Was habe ich morgen?", in: AppData(), now: now, calendar: cal), "without a timetable the dates answer")
    }
}

final class PenCaseTests: XCTestCase {
    func testPickingAndDoubleTap() {
        var p = PenCase()
        p.pick(.marker)
        p.switchEraser()
        XCTAssertEqual(p.tool, .eraser)
        p.switchEraser()
        XCTAssertEqual(p.tool, .marker, "back to what was in the hand")
        p.switchPrevious()
        XCTAssertEqual(p.tool, .eraser)
        p.pick(.eraser)
        XCTAssertEqual(p.previous, .marker, "picking the same again changes nothing")
    }

    func testEachPenHasItsOwnColours() {
        var p = PenCase()
        p.inks?.color = 2
        p.setColor(0x123456)
        p.setWidth(3.3)
        p.pick(.marker)
        XCTAssertNotEqual(p.inks?.currentColor, 0x123456)
        p.setColor(0xFFFF0000)
        XCTAssertEqual(p.marker.colors[0], 0xFF0000)
        p.pick(.lasso)
        XCTAssertNil(p.inks)
        p.setColor(1)
        p.pick(.pen)
        XCTAssertEqual(p.inks?.currentColor, 0x123456)
        XCTAssertEqual(p.inks?.currentWidth, 3.3)
        XCTAssertEqual(PenCase.read(try? JSONEncoder().encode(p)), p)
    }

    func testBrokenCaseStartsAnew() {
        XCTAssertEqual(PenCase.read(nil), PenCase())
        XCTAssertEqual(PenCase.read(Data("{}".utf8)), PenCase())
        var p = PenCase()
        p.pen.color = 9
        XCTAssertEqual(PenCase.read(try? JSONEncoder().encode(p)), PenCase())
    }
}

final class OpenFileTests: XCTestCase {
    let s = Subject(name: "Mathe")
    lazy var heft = Note(subjectID: s.id, title: "Heft", body: "Seite eins handelt von Vektoren im Raum.\nDie Tangente berührt den Graphen in einem Punkt.", pageCount: 2, pageStarts: [0, 1])
    lazy var skript = Note(subjectID: s.id, title: "Skript", body: "Das Integral ist die Fläche unter dem Graphen von f.")

    private func ask(_ q: String, page: Int? = nil, alone: Bool = false, _ notes: [Note]? = nil) async -> TutorReply {
        await OpenFile.reply(to: q, open: OpenFile(note: heft.id, page: page, isAlone: alone), tutor: NotesSearchTutor(), subject: s, notes: notes ?? [skript, heft], now: Date())
    }

    func testThisFileFirstThenTheOthers() async {
        let here = await ask("Was ist eine Tangente?")
        XCTAssertEqual(here.refs, [SourceRef(note: heft.id, page: 2)])
        let other = await ask("Was ist ein Integral?")
        XCTAssertEqual(other.refs.map(\.note), [skript.id])
        XCTAssertTrue(other.text.hasPrefix("In „Heft“ steht dazu nichts, aber in deiner anderen Datei:"), other.text)
        let nowhere = await ask("Was ist Osmose?")
        XCTAssertEqual(nowhere.text, "Dazu steht nichts in „Heft“ und auch nichts in deiner anderen Datei zu Mathe.")
        let alone = await ask("Was ist ein Integral?", alone: true)
        XCTAssertTrue(alone.sources.isEmpty)
        XCTAssertTrue(alone.text.hasPrefix("In „Heft“ steht dazu nichts."), alone.text)
    }

    func testAboutThisPage() async {
        let r = await ask("Worum geht es hier?", page: 2)
        XCTAssertEqual(r.refs, [SourceRef(note: heft.id, page: 2)])
        XCTAssertTrue(r.text.contains("Tangente") && !r.text.contains("Vektoren"), r.text)
    }

    func testAppleModelGetsThePage() async {
        struct Fake: TextGenerator {
            func generate(instructions: String, prompt: String) async throws -> GeneratedAnswer {
                XCTAssertTrue(prompt.contains("Tangente") && !prompt.contains("Vektoren"), prompt)
                return .sentences([GroundedSentence(text: "Die Tangente berührt den Graphen in einem Punkt.", passages: [1])])
            }
        }
        let r = await OpenFile.reply(to: "Fass diese Seite kurz zusammen", open: OpenFile(note: heft.id, page: 2), tutor: GroundedTutor(generator: Fake()), subject: s, notes: [heft, skript], now: Date())
        XCTAssertEqual(r.origin, .model)
        XCTAssertEqual(r.refs, [SourceRef(note: heft.id, page: 2)])
    }

    func testLockedOrMissingFileIsNotUsed() async {
        let r = await ask("Was ist ein Integral?", [skript])
        XCTAssertEqual(r.refs.map(\.note), [skript.id])
        XCTAssertFalse(r.text.contains("steht dazu nichts"))
    }

    func testTheOpenFileComesFirstForTheStrongModel() {
        var old = heft
        old.addedAt = .distantPast
        let shelf = CloudTutor.Shelf(notes: [skript, old], subjects: [], first: old.id)
        XCTAssertEqual(shelf.key(of: old.id), "D1")
        let b = CloudTutor.beside(OpenFile(note: old.id, page: 2), shelf)!
        XCTAssertTrue(b.text.contains("Geöffnet ist gerade D1, aufgeschlagen ist S. 2"), b.text)
        XCTAssertTrue(b.text.contains("[D1 S. 1]") && b.text.contains("Ihr Text:"), "a short file goes along whole")
        XCTAssertEqual(b.pages.count, 2)
        let short = CloudTutor.beside(OpenFile(note: old.id, page: 2, isAlone: true), shelf, most: 50)!
        XCTAssertFalse(short.text.contains("[D1 S. 1]"))
        XCTAssertEqual(short.pages, [CloudTutor.Page(note: old.id, page: 2)])
        XCTAssertTrue(short.text.contains("sollst du für diese Frage nicht benutzen"))
        XCTAssertNil(CloudTutor.beside(OpenFile(note: UUID()), shelf))
        let system = CloudTutor.instructions(s, shelf, [], [s], Date(), beside: b.text, timetable: ["- Do"])
        XCTAssertTrue(system.contains("Stundenplan der nächsten Tage:\n- Do") && system.hasSuffix(b.text))
    }

    func testConversationsKnowTheirFile() {
        let chat = UUID()
        let all = [ChatMessage(subjectID: s.id, chat: chat, file: heft.id, role: .student, text: "a", at: Date(timeIntervalSince1970: 1)),
                   ChatMessage(subjectID: s.id, chat: UUID(), role: .student, text: "b", at: Date(timeIntervalSince1970: 2))]
        XCTAssertEqual(Chats.conversations(of: s.id, in: all).map(\.file), [nil, heft.id])
    }
}
