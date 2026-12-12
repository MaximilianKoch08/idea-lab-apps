import XCTest
@testable import FaecherCore

final class SyncTests: XCTestCase {
    let berlin = TimeZone(identifier: "Europe/Berlin")!
    lazy var cal = Schedule.germanCalendar(timeZone: berlin)
    lazy var schedule = Schedule(calendar: cal)

    func date(_ d: Int, _ h: Int = 12, _ mi: Int = 0, month: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h, minute: mi))!
    }

    // Saturday 12 Dec 2026, noon.
    var now: Date { date(12) }
    let ma = Subject(name: "Mathe LK", short: "MA")
    let de = Subject(name: "Deutsch", short: "DE")

    func ev(_ uid: String?, _ title: String, _ start: Date, minutes: Int? = 90, description: String = "", recurring: Bool = false) -> CalendarEvent {
        CalendarEvent(uid: uid, summary: title, description: description, categories: [], start: start, allDay: false,
                      end: minutes.map { start.addingTimeInterval(TimeInterval($0 * 60)) }, recurring: recurring)
    }

    func testWebUntisLessonsAreSkipped() {
        var events: [CalendarEvent] = []
        for week in 0..<3 {
            events.append(ev("m\(week)", "Mathe LK", date(14 + 7 * week, 8, 0)))
            events.append(ev("d\(week)", "Deutsch", date(15 + 7 * week, 9, 40)))
        }
        events.append(ev("k1", "Klausur Mathe", date(16, 8, 0)))          // a kind: kept
        events.append(ev("x1", "Wandertag", date(17, 8, 0), minutes: 360))  // long: kept
        events.append(ev("r1", "Physik", date(18, 10, 0), recurring: true)) // series: skipped
        var deadlines: [Deadline] = []
        let r = CalendarImporter().merge(events, into: &deadlines, subjects: [ma, de], now: now, calendar: cal)
        XCTAssertEqual(r.skippedLessons, 7)
        XCTAssertEqual(r.added, 2)
        XCTAssertEqual(Set(deadlines.map(\.title)), ["Klausur Mathe", "Wandertag"])
    }

    func testOneOffShortEventIsNotALesson() {
        var deadlines: [Deadline] = []
        let r = CalendarImporter().merge([ev("e", "Elternsprechtag", date(15, 16))], into: &deadlines, subjects: [], now: now, calendar: cal)
        XCTAssertEqual(r.skippedLessons, 0)
        XCTAssertEqual(r.added, 1)
    }

    func testParserReadsEndDurationAndRRule() {
        let ics = """
        BEGIN:VEVENT
        UID:a
        SUMMARY:Mathe
        DTSTART:20261214T070000Z
        DTEND:20261214T083000Z
        RRULE:FREQ=WEEKLY
        END:VEVENT
        BEGIN:VEVENT
        UID:b
        SUMMARY:Deutsch
        DTSTART:20261214T070000Z
        DURATION:PT1H30M
        END:VEVENT
        """
        let e = ICSParser.parse(ics, defaultTimeZone: berlin)
        XCTAssertEqual(e.count, 2)
        XCTAssertEqual(e[0].end.map { $0.timeIntervalSince(e[0].start) }, 5400)
        XCTAssertTrue(e[0].recurring)
        XCTAssertEqual(e[1].end.map { $0.timeIntervalSince(e[1].start) }, 5400)
        XCTAssertFalse(e[1].recurring)
    }

    func testVanishedFutureEventsAreRemovedOnlyFromTheLink() {
        var deadlines: [Deadline] = []
        let first = [ev("a", "Abgabe Blatt 5", date(14), minutes: nil), ev("b", "Abgabe Blatt 6", date(21), minutes: nil)]
        _ = CalendarImporter().merge(first, into: &deadlines, subjects: [], now: now, calendar: cal)
        // An old, done and a manual one must survive.
        deadlines.append(Deadline(subjectID: nil, title: "eigene", kind: .test, due: date(20)))
        var doneOne = Deadline(subjectID: nil, title: "erledigt", kind: .abgabe, due: date(20), source: .calendar, externalID: "z")
        doneOne.done = true
        deadlines.append(doneOne)

        var copy = deadlines
        let fileImport = CalendarImporter().merge([first[0]], into: &copy, subjects: [], now: now, calendar: cal)
        XCTAssertEqual(fileImport.removed, 0)

        let r = CalendarImporter().merge([first[0]], into: &deadlines, subjects: [], now: now, calendar: cal, removeMissing: true)
        XCTAssertEqual(r.removed, 1)
        XCTAssertEqual(Set(deadlines.map(\.title)), ["Abgabe Blatt 5", "eigene", "erledigt"])
    }

    func testEarlierImportedLessonsAreCleanedUp() {
        var deadlines = [Deadline(subjectID: nil, title: "Mathe LK", kind: .sonstiges, due: date(14, 8), source: .calendar, externalID: "m0")]
        let lessons = (0..<2).map { ev("m\($0)", "Mathe LK", date(14 + 7 * $0, 8)) }
        let r = CalendarImporter().merge(lessons, into: &deadlines, subjects: [], now: now, calendar: cal, removeMissing: true)
        XCTAssertEqual(r.removed, 1)
        XCTAssertTrue(deadlines.isEmpty)
    }

    func testEventsWithoutUIDAreNotDuplicated() {
        var deadlines: [Deadline] = []
        let e = ev(nil, "Abgabe Essay", date(16), minutes: nil)
        _ = CalendarImporter().merge([e, e], into: &deadlines, subjects: [], now: now, calendar: cal)
        _ = CalendarImporter().merge([e], into: &deadlines, subjects: [], now: now, calendar: cal)
        XCTAssertEqual(deadlines.count, 1)
    }

    func testDescriptionIsLastResortWithoutLinksOrShortCodes() {
        let importer = CalendarImporter()
        // Title wins over the description.
        let a = ev("a", "Abgabe Deutsch", date(16), description: "Mathe LK Kurs")
        XCTAssertEqual(importer.match(a, subjects: [ma, de])?.id, de.id)
        // A link mentioning "mathe" and a bare "MA" in the text do not match.
        let b = ev("b", "Abgabe Blatt", date(16), description: "Siehe https://schule.de/mathe/blatt MA")
        XCTAssertNil(importer.match(b, subjects: [ma, de]))
        // The full name in the description still matches.
        let c = ev("c", "Abgabe Blatt", date(16), description: "Kurs: Deutsch Q1")
        XCTAssertEqual(importer.match(c, subjects: [ma, de])?.id, de.id)
    }

    func testRemindersSkipPlainEntriesAndPutExamsFirst() {
        var deadlines: [Deadline] = (0..<70).map {
            Deadline(subjectID: nil, title: "HA \($0)", kind: .hausaufgabe, due: date(14, 8).addingTimeInterval(TimeInterval($0) * 3600))
        }
        deadlines.append(Deadline(subjectID: nil, title: "Stunde", kind: .sonstiges, due: date(14, 8)))
        deadlines.append(Deadline(subjectID: nil, title: "Klausur", kind: .klausur, due: date(28, 8)))
        let plan = ReminderPlan.make(AppData(deadlines: deadlines), now: now, calendar: cal)
        XCTAssertEqual(plan.count, ReminderPlan.cap)
        XCTAssertFalse(plan.contains { $0.body == "Stunde" })
        XCTAssertEqual(plan.filter { $0.body == "Klausur" }.count, 2)
        XCTAssertEqual(plan.map(\.at), plan.map(\.at).sorted())
    }

    func testOverdueLabels() {
        let d1 = Deadline(subjectID: nil, title: "x", kind: .abgabe, due: date(12, 8))
        XCTAssertEqual(schedule.overdueLabel(for: d1, now: now), "seit 08:00 überfällig")
        let d2 = Deadline(subjectID: nil, title: "x", kind: .abgabe, due: date(11, 23, 59))
        XCTAssertEqual(schedule.overdueLabel(for: d2, now: now), "seit gestern überfällig")
        let d3 = Deadline(subjectID: nil, title: "x", kind: .abgabe, due: date(9, 8))
        XCTAssertEqual(schedule.overdueLabel(for: d3, now: now), "seit 3 Tagen überfällig")
    }
}
