import XCTest
@testable import FaecherCore

final class AutoRefreshTests: XCTestCase {
    let berlin = TimeZone(identifier: "Europe/Berlin")!
    lazy var schedule = Schedule(calendar: Schedule.germanCalendar(timeZone: berlin))

    func date(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        schedule.calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: mi))!
    }

    func testNoLinkNeverRefreshes() {
        XCTAssertFalse(AutoRefresh.isDue(hasLink: false, lastSuccess: nil, lastAttempt: nil, now: date(12, 9)))
    }

    func testFirstTimeAndAfterSixHours() {
        XCTAssertTrue(AutoRefresh.isDue(hasLink: true, lastSuccess: nil, lastAttempt: nil, now: date(12, 9)))
        XCTAssertFalse(AutoRefresh.isDue(hasLink: true, lastSuccess: date(12, 9), lastAttempt: nil, now: date(12, 14, 59)))
        XCTAssertTrue(AutoRefresh.isDue(hasLink: true, lastSuccess: date(12, 9), lastAttempt: nil, now: date(12, 15)))
    }

    func testFailedAttemptWaitsHalfAnHour() {
        let last = date(11, 8)
        XCTAssertFalse(AutoRefresh.isDue(hasLink: true, lastSuccess: last, lastAttempt: date(12, 9), now: date(12, 9, 20)))
        XCTAssertTrue(AutoRefresh.isDue(hasLink: true, lastSuccess: last, lastAttempt: date(12, 9), now: date(12, 9, 30)))
    }

    func testClockSetBackStillRefreshes() {
        XCTAssertTrue(AutoRefresh.isDue(hasLink: true, lastSuccess: date(20, 9), lastAttempt: nil, now: date(12, 9)))
    }

    func testAgoLabels() {
        let now = date(12, 15)
        XCTAssertEqual(AutoRefresh.agoLabel(now.addingTimeInterval(-20), now: now, schedule: schedule), "gerade eben")
        XCTAssertEqual(AutoRefresh.agoLabel(date(12, 14, 59), now: now, schedule: schedule), "vor 1 Minute")
        XCTAssertEqual(AutoRefresh.agoLabel(date(12, 14, 35), now: now, schedule: schedule), "vor 25 Minuten")
        XCTAssertEqual(AutoRefresh.agoLabel(date(12, 14), now: now, schedule: schedule), "vor 1 Stunde")
        XCTAssertEqual(AutoRefresh.agoLabel(date(12, 7), now: now, schedule: schedule), "vor 8 Stunden")
        XCTAssertEqual(AutoRefresh.agoLabel(date(11, 20), now: now, schedule: schedule), "gestern")
        XCTAssertEqual(AutoRefresh.agoLabel(date(8, 20), now: now, schedule: schedule), "vor 4 Tagen")
        // Just after midnight, an import from late last night is hours ago, not "gestern".
        XCTAssertEqual(AutoRefresh.agoLabel(date(11, 22), now: date(12, 0, 30), schedule: schedule), "vor 2 Stunden")
    }
}
