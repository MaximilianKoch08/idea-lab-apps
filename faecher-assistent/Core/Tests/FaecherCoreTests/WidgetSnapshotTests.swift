import XCTest
@testable import FaecherCore

final class WidgetSnapshotTests: XCTestCase {
    let berlin = TimeZone(identifier: "Europe/Berlin")!
    lazy var schedule = Schedule(calendar: Schedule.germanCalendar(timeZone: berlin))

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date {
        schedule.calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // Saturday 12 Dec 2026, noon.
    var now: Date { date(2026, 12, 12) }
    let ma = Subject(name: "Mathe LK", short: "MA", colorIndex: 0)

    func dl(_ title: String, _ due: Date, done: Bool = false, subject: Bool = true, allDay: Bool = false) -> Deadline {
        Deadline(subjectID: subject ? ma.id : nil, title: title, kind: .klausur, due: due, allDay: allDay, done: done)
    }

    func snapshot(_ deadlines: [Deadline]) -> WidgetSnapshot {
        WidgetSnapshot.make(from: AppData(subjects: [ma], deadlines: deadlines), now: now, schedule: schedule)
    }

    func testNextThreeOpenSkipsDone() {
        let s = snapshot([
            dl("d", date(2026, 12, 17)), dl("a", date(2026, 12, 13)), dl("x", date(2026, 12, 13, 8), done: true),
            dl("b", date(2026, 12, 14)), dl("c", date(2026, 12, 15)),
        ])
        let sel = s.selection(now: now, schedule: schedule)
        XCTAssertEqual(sel.items.map(\.title), ["a", "b", "c"])
        XCTAssertEqual(sel.overdueCount, 0)
        XCTAssertEqual(sel.moreCount, 1)
        XCTAssertEqual(sel.items.first?.subjectShort, "MA")
        XCTAssertEqual(sel.items.first?.colorIndex, 0)
    }

    func testOverdueFirstButNeverHidesWhatIsNext() {
        let s = snapshot([
            dl("old1", date(2026, 12, 8)), dl("old2", date(2026, 12, 10)), dl("old3", date(2026, 12, 11)),
            dl("next", date(2026, 12, 14)), dl("later", date(2026, 12, 20)),
        ])
        let sel = s.selection(now: now, schedule: schedule)
        // Most recent misses first, then the next upcoming one.
        XCTAssertEqual(sel.items.map(\.title), ["old3", "old2", "next"])
        XCTAssertEqual(sel.overdueCount, 3)
    }

    func testOnlyOverdueFillsAllRows() {
        let s = snapshot([dl("a", date(2026, 12, 9)), dl("b", date(2026, 12, 10)), dl("c", date(2026, 12, 11)), dl("d", date(2026, 12, 11, 13))])
        XCTAssertEqual(s.selection(now: date(2026, 12, 12, 14), schedule: schedule).items.map(\.title), ["d", "c", "b"])
    }

    func testStaleOverdueIsLeftOut() {
        let s = snapshot([dl("ancient", date(2026, 11, 1)), dl("soon", date(2026, 12, 14))])
        XCTAssertEqual(s.items.map(\.title), ["soon"])
    }

    func testSelectionMovesWithTime() {
        // Snapshot written Saturday; on Monday afternoon the Monday-morning item is overdue.
        let s = snapshot([dl("mon", date(2026, 12, 14, 8)), dl("tue", date(2026, 12, 15, 8))])
        let monday = date(2026, 12, 14, 15)
        let sel = s.selection(now: monday, schedule: schedule)
        XCTAssertEqual(sel.items.map(\.title), ["mon", "tue"])
        XCTAssertEqual(sel.overdueCount, 1)
        XCTAssertEqual(schedule.relativeLabel(for: sel.items[1].due, now: monday), "morgen")
    }

    func testEmptyStates() {
        let none = WidgetSnapshot.make(from: AppData(), now: now, schedule: schedule)
        XCTAssertFalse(none.hasSubjects)
        XCTAssertFalse(none.hasAnyDeadline)
        XCTAssertTrue(none.selection(now: now, schedule: schedule).items.isEmpty)
        let allDone = snapshot([dl("a", date(2026, 12, 14), done: true)])
        XCTAssertTrue(allDone.items.isEmpty)
        XCTAssertTrue(allDone.hasAnyDeadline)
    }

    func testWithoutSubject() {
        let s = snapshot([dl("frei", date(2026, 12, 14), subject: false)])
        XCTAssertNil(s.items[0].subjectShort)
        XCTAssertNil(s.items[0].colorIndex)
    }

    func testChangeDatesIncludeMidnightsAndDueTimes() {
        let s = snapshot([dl("a", date(2026, 12, 12, 18)), dl("b", date(2026, 12, 14), allDay: true)])
        let dates = s.changeDates(after: now, schedule: schedule)
        XCTAssertEqual(dates.first, date(2026, 12, 12, 18).addingTimeInterval(1))
        XCTAssertTrue(dates.contains(date(2026, 12, 13, 0)))
        XCTAssertTrue(dates.contains(date(2026, 12, 15, 0)))
        XCTAssertEqual(dates, dates.sorted())
    }

    func testRoundTripAndDamaged() {
        let s = snapshot([dl("a", date(2026, 12, 14))])
        XCTAssertEqual(WidgetSnapshot.decode(s.encoded()), s)
        XCTAssertNil(WidgetSnapshot.decode(Data("nope".utf8)))
    }
}
