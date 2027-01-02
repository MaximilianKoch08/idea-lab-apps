import XCTest
@testable import FaecherCore

final class CancellationTests: XCTestCase {
    private let cal = Schedule.germanCalendar(timeZone: TimeZone(identifier: "Europe/Berlin")!)
    private var schedule: Schedule { Schedule(calendar: cal) }
    private func date(_ d: Int, _ h: Int = 0, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
    /// Thursday, 16:20.
    private var now: Date { date(10, 16, 20) }
    private let physics = Subject(name: "Physik")

    private func event(_ name: String, _ d: Int, _ h: Int, _ extra: String = "") -> String {
        let day = d < 10 ? "0\(d)" : "\(d)", hour = h < 10 ? "0\(h)" : "\(h)", next = h + 1 < 10 ? "0\(h + 1)" : "\(h + 1)"
        return "BEGIN:VEVENT\nUID:\(name)\(d)-\(h)\nSUMMARY:\(name)\nDTSTART;TZID=Europe/Berlin:202612\(day)T\(hour)0000\nDTEND;TZID=Europe/Berlin:202612\(day)T\(next)0000\n\(extra)END:VEVENT\n"
    }
    /// Three weeks with Mathe, Physik and Deutsch each Monday and Friday.
    private func plan(_ change: (String, Int, Int) -> String? = { _, _, _ in nil }) -> [String] {
        [4, 7, 11, 14, 18, 21].flatMap { d in [("Mathe", 8), ("Physik", 9), ("Deutsch", 10)].map { n, h in change(n, d, h) ?? event(n, d, h) } }
    }
    private func load(_ a: inout AppData, _ events: [String], at: Date, feed: CalendarFeed = .second, compare: Bool = true) {
        let e = ICSParser.parse("BEGIN:VCALENDAR\n" + events.joined() + "END:VCALENDAR")
        a.takeLessons(CalendarImporter().timetable(in: e, subjects: a.subjects, names: a.lessonNames, now: at, feed: feed, calendar: cal), from: feed, comparedAt: compare ? at : nil, calendar: cal)
    }
    private func loaded() -> AppData {
        var a = AppData(subjects: [physics])
        load(&a, plan(), at: now)
        return a
    }
    private func found(_ a: AppData, _ at: Date) -> [CancelledLessons] { a.cancellations(now: at, calendar: cal) }
    private var later: Date { now.addingTimeInterval(3600) }

    func testMarkedByTheCalendar() {
        var a = loaded()
        XCTAssertEqual(found(a, now), [])
        let changed = plan { n, d, h in n == "Physik" && d == 11 ? self.event(n, d, h, "STATUS:CANCELLED\n") : nil }
        load(&a, changed, at: later)
        let c = found(a, later)
        XCTAssertEqual(c.map(\.title), ["Physik entfällt"])
        XCTAssertEqual(c.first?.subjectID, physics.id)
        XCTAssertEqual(CancellationText.detail(c[0], now: later, schedule: schedule), "morgen, 9:00–10:00")
        XCTAssertEqual(a.cancellations(at: later, now: later, calendar: cal).count, 1)
        // The next round finds nothing new, and the first finding keeps its time.
        let third = later.addingTimeInterval(3600)
        load(&a, changed, at: third)
        XCTAssertEqual(a.cancellations(at: third, now: third, calendar: cal), [])
        XCTAssertEqual(found(a, third).first?.foundAt, later)
        // It takes place after all.
        load(&a, plan(), at: third.addingTimeInterval(60))
        XCTAssertEqual(found(a, third), [])
    }

    func testNameSaysIt() {
        var a = loaded()
        load(&a, plan { n, d, h in n == "Physik" && d == 11 ? self.event("Physik entfällt", d, h) : nil }, at: later)
        XCTAssertEqual(found(a, later).map(\.title), ["Physik entfällt"])
        XCTAssertFalse(a.calendarLessons.contains { $0.isMissing == true })
        XCTAssertFalse(CalendarLesson.saysCancelled("Ausfallrechnung"))
        XCTAssertTrue(CalendarLesson.saysCancelled("Mathe (fällt aus)"))
    }

    func testGoneFromTheCalendar() {
        var a = loaded()
        let without = plan { n, d, _ in n == "Physik" && d == 14 ? "" : nil }
        load(&a, without, at: later)
        XCTAssertEqual(found(a, later).map(\.title), ["Physik entfällt wohl"])
        XCTAssertEqual(CancellationText.detail(found(a, later)[0], now: later, schedule: schedule), "Mo 14.12., 9:00–10:00 · nicht mehr im Kalender")
        // It stays in the plan as a cancelled one, also after the next round, but is found only once.
        let third = later.addingTimeInterval(3600)
        load(&a, without, at: third)
        let day = Timetable.day(date(14), in: a, calendar: cal)
        XCTAssertEqual(day.blocks.filter(\.isCancelled).map(\.title), ["Physik"])
        XCTAssertEqual(day.blocks.count, 3)
        XCTAssertEqual(a.cancellations(at: third, now: third, calendar: cal), [])
        // Back again.
        load(&a, plan(), at: third)
        XCTAssertEqual(Timetable.day(date(14), in: a, calendar: cal).blocks.filter(\.isCancelled).count, 0)
        // After the lesson nobody needs to hear of it.
        load(&a, without, at: third)
        XCTAssertEqual(found(a, date(14, 12)), [])
        XCTAssertEqual(try AppData.decode(a.encoded()).calendarLessons, a.calendarLessons)
    }

    func testNoAlarm() {
        func after(_ events: [String], _ at: Date? = nil, compare: Bool = true) -> [CancelledLessons] {
            var a = loaded()
            load(&a, events, at: at ?? later, compare: compare)
            return found(a, at ?? later)
        }
        XCTAssertEqual(after([]), [], "came back empty")
        XCTAssertEqual(after(Array(plan().prefix(9))), [], "ends earlier than before")
        XCTAssertEqual(after(plan { n, _, _ in n == "Physik" ? "" : nil }), [], "course left, or renamed")
        XCTAssertEqual(after(plan { n, d, _ in n != "Mathe" && d != 21 ? "" : nil }), [], "a large part is gone")
        XCTAssertEqual(after(plan { n, d, h in n == "Physik" && d == 14 ? self.event(n, d, 13) : nil }), [], "moved on the same day")
        XCTAssertEqual(after(plan { n, d, h in n == "Physik" && d == 14 ? self.event(n, 16, h) : nil }), [], "moved to another day")
        XCTAssertEqual(after(plan { n, d, h in n == "Physik" && d == 14 ? self.event("Vertretung Chemie", d, h) : nil }), [], "something else then")
        XCTAssertEqual(after(plan { n, d, h in n == "Physik" && d == 14 ? self.event(n, d, h, "LOCATION:Ph 3\n") : nil }), [], "another room")
        XCTAssertEqual(after(plan { n, d, h in n == "Physik" && d == 14 ? self.event(n, d, h, "STATUS:CANCELLED\n") + self.event(n, d, h, "LOCATION:Ph 3\n") : nil }), [], "cancelled and put in again")
        XCTAssertEqual(after(plan { n, d, _ in n == "Physik" && d == 14 ? "" : nil }, date(14, 9, 30)), [], "already on")
        XCTAssertEqual(after(plan { n, d, _ in n == "Physik" && d == 14 ? "" : nil }, compare: false), [], "another link")
    }

    func testFirstLoadIsNoNews() {
        var a = AppData(subjects: [physics])
        load(&a, plan { n, d, h in n == "Physik" && d == 11 ? self.event(n, d, h, "STATUS:CANCELLED\n") : nil }, at: now)
        XCTAssertEqual(found(a, now), [])
        XCTAssertEqual(Timetable.day(date(11), in: a, calendar: cal).blocks.filter(\.isCancelled).count, 1)
    }

    func testStillInTheOtherCalendar() {
        var a = loaded()
        load(&a, plan(), at: now, feed: .first)
        let without = plan { n, d, _ in n == "Physik" && d == 14 ? "" : nil }
        load(&a, without, at: later)
        XCTAssertEqual(found(a, later), [])
        load(&a, without, at: later, feed: .first)
        XCTAssertEqual(found(a, later).count, 1)
    }

    func testSeriesWithAnException() {
        func series(_ more: String) -> [String] { ["BEGIN:VEVENT\nUID:s\nSUMMARY:Physik VO\nDTSTART;TZID=Europe/Berlin:20261201T081500\nDTEND;TZID=Europe/Berlin:20261201T094500\nRRULE:FREQ=WEEKLY;UNTIL=20270209T230000Z\n\(more)END:VEVENT\n"] }
        var a = AppData(subjects: [physics])
        load(&a, series(""), at: now)
        load(&a, series("EXDATE;TZID=Europe/Berlin:20261215T081500\n"), at: later)
        XCTAssertEqual(found(a, later).map(\.start), [date(15, 8, 15)])
    }

    func testFeedAndNotification() {
        var a = loaded()
        load(&a, plan { n, d, h in d == 11 && n != "Mathe" ? self.event(n, d, h, "STATUS:CANCELLED\n") : nil }, at: later)
        func rows(_ since: Date) -> [FeedItem] { FeedBuilder.build(a, now: later, since: since, schedule: schedule).filter { $0.kind == .cancelled } }
        XCTAssertEqual(rows(now).map(\.title), ["Physik entfällt", "Deutsch entfällt"])
        XCTAssertEqual(rows(now).first?.lessonDay, date(11, 9))
        XCTAssertEqual(rows(later), [])
        let c = found(a, later)
        let many = CancellationText.notification(c, now: later, schedule: schedule)
        XCTAssertEqual(many?.title, "2 Stunden entfallen")
        XCTAssertEqual(many?.body, "Physik (morgen), Deutsch (morgen)")
        let one = CancellationText.notification([c[0]], now: later, schedule: schedule)
        XCTAssertEqual(one?.title, "Physik entfällt morgen")
        XCTAssertEqual(one?.body, "9:00–10:00")
        XCTAssertNil(CancellationText.notification([], now: later))
        XCTAssertTrue(CancellationText.isQuiet(date(11, 3), calendar: cal))
        XCTAssertFalse(CancellationText.isQuiet(date(11, 6, 30), calendar: cal))
    }

    func testDoubleLessonsAndManyDays() {
        var a = AppData(subjects: [physics])
        func l(_ d: Int, _ h: Int, _ name: String) -> CalendarLesson {
            var l = CalendarLesson(title: name, start: date(d, h), end: date(d, h, 45), isCancelled: true, feed: .second)
            l.cancelledAt = now
            return l
        }
        a.calendarLessons = [l(11, 8, "A"), l(11, 9, "A"), l(11, 13, "A")]
        XCTAssertEqual(found(a, now).map(\.count), [2, 1])
        a.calendarLessons = (11...18).flatMap { d in [l(d, 8, "A"), l(d, 10, "B")] }
        let rows = FeedBuilder.build(a, now: now, since: date(1), schedule: schedule)
        XCTAssertEqual(rows.map(\.title), Array(repeating: "2 Stunden entfallen", count: 4) + ["An 4 weiteren Tagen entfällt etwas"])
        XCTAssertEqual(rows.first?.detail, "morgen · A, B")
        XCTAssertEqual(rows.last?.detail, "ab Di 15.12.")
    }

    func testCompleteCalendar() {
        let whole = "BEGIN:VCALENDAR\r\n" + event("A", 1, 8) + "END:VCALENDAR\r\n"
        XCTAssertTrue(ICSParser.isComplete(whole))
        XCTAssertTrue(ICSParser.isComplete("BEGIN:VCALENDAR\nEND:VCALENDAR"))
        XCTAssertFalse(ICSParser.isComplete(String(whole.dropLast(20))))
        XCTAssertFalse(ICSParser.isComplete("BEGIN:VCALENDAR\nBEGIN:VEVENT\nEND:VCALENDAR"))
    }
}
