import XCTest
@testable import FaecherCore

final class GradesTests: XCTestCase {
    let ma = Subject(name: "Mathe LK")
    let de = Subject(name: "Deutsch")
    let day = Date(timeIntervalSince1970: 1_797_850_000)

    func g(_ points: Int, _ kind: GradeKind, _ s: Subject? = nil, _ hj: Halbjahr = .q11, daysAgo: Int = 0) -> Grade {
        Grade(subjectID: (s ?? ma).id, points: points, kind: kind, date: day.addingTimeInterval(Double(-daysAgo) * 86400), halbjahr: hj)
    }

    func testNoteLabels() {
        let expected = [15: "1+", 14: "1", 13: "1-", 12: "2+", 11: "2", 10: "2-", 9: "3+", 8: "3", 7: "3-",
                        6: "4+", 5: "4", 4: "4-", 3: "5+", 2: "5", 1: "5-", 0: "6"]
        for (p, n) in expected { XCTAssertEqual(GradeScale.note(for: p), n, "\(p) Punkte") }
    }

    func testRoundingHalfUp() {
        XCTAssertEqual(GradeScale.round(7.5), 8)
        XCTAssertEqual(GradeScale.round(7.49), 7)
        XCTAssertEqual(GradeScale.round(0.5), 1)
        XCTAssertEqual(GradeScale.round(14.5), 15)
        XCTAssertEqual(GradeScale.round(15.4), 15)
        XCTAssertEqual(GradeScale.round(-0.2), 0)
        // 0.3·7 + 0.7·(23/3) is 7.5 on paper but 7.4999… in floating point.
        XCTAssertEqual(GradeScale.round(0.3 * 7 + 0.7 * 7.714285714285714), 8)
        XCTAssertEqual(GradeScale.format(9.666), "9,7")
        XCTAssertEqual(GradeScale.format(10), "10")
        XCTAssertEqual(GradeScale.format(7.5), "7,5")
    }

    func testNoGradesNoAverage() {
        XCTAssertNil(GradeBook.average([], subjectID: ma.id, halbjahr: .q11))
        // Grades in another Halbjahr or another subject do not count.
        XCTAssertNil(GradeBook.average([g(10, .klausur, de), g(12, .klausur, ma, .e2)], subjectID: ma.id, halbjahr: .q11))
        XCTAssertNil(GradeBook.overall(AppData(subjects: [ma, de]), halbjahr: .q11))
        XCTAssertNil(GradeBook.currentHalbjahr(AppData()))
    }

    func testFiftyFiftyWeighting() {
        // Klausur 9; mündlich/sonstige (12 + 7 + 11) / 3 = 10 → (9 + 10) / 2 = 9.5 → 10.
        let a = GradeBook.average([g(9, .klausur), g(12, .muendlich), g(7, .sonstige), g(11, .sonstige)],
                                  subjectID: ma.id, halbjahr: .q11)!
        XCTAssertEqual(a.exact, 9.5, accuracy: 1e-9)
        XCTAssertEqual(a.points, 10)
        XCTAssertEqual(a.note, "2-")
        XCTAssertEqual(a.count, 4)
    }

    func testCustomWeighting() {
        let grades = [g(6, .klausur), g(12, .muendlich)]
        XCTAssertEqual(GradeBook.average(grades, subjectID: ma.id, halbjahr: .q11, writtenShare: 0.6)!.exact, 8.4, accuracy: 1e-9)
        XCTAssertEqual(GradeBook.average(grades, subjectID: ma.id, halbjahr: .q11, writtenShare: 1)!.points, 6)
        XCTAssertEqual(GradeBook.average(grades, subjectID: ma.id, halbjahr: .q11, writtenShare: 0)!.points, 12)
        // Out-of-range weights are clamped.
        XCTAssertEqual(GradeBook.average(grades, subjectID: ma.id, halbjahr: .q11, writtenShare: 2.5)!.points, 6)
        var s = ma
        s.writtenWeight = 0.75
        XCTAssertEqual(GradeBook.writtenShare(s), 0.75)
        XCTAssertEqual(GradeBook.weighting(s), .written3to1)
        XCTAssertEqual(GradeBook.writtenShare(de), 0.5)
        XCTAssertEqual(GradeBook.weighting(de), .equal)
        // Percent values from test builds (50 = 50 %) still read right.
        s.writtenWeight = 50
        XCTAssertEqual(GradeBook.writtenShare(s), 0.5)
    }

    func testOnlyOneKindUsesThatKind() {
        // Only Klausuren: their mean, whatever the weighting.
        let written = GradeBook.average([g(7, .klausur), g(8, .klausur)], subjectID: ma.id, halbjahr: .q11, writtenShare: 0.7)!
        XCTAssertEqual(written.exact, 7.5, accuracy: 1e-9)
        XCTAssertEqual(written.points, 8)
        // Only mündlich and sonstige: their mean.
        let other = GradeBook.average([g(13, .muendlich), g(10, .sonstige)], subjectID: ma.id, halbjahr: .q11, writtenShare: 0.7)!
        XCTAssertEqual(other.exact, 11.5, accuracy: 1e-9)
        XCTAssertEqual(other.points, 12)
        XCTAssertEqual(other.note, "2+")
    }

    func testOverallUsesRoundedSubjectPoints() {
        var data = AppData(subjects: [ma, de, Subject(name: "Physik")])
        data.grades = [g(9, .klausur), g(10, .muendlich),       // 9.5 → 10
                       g(13, .klausur, de), g(12, .muendlich, de), // 12.5 → 13
                       g(3, .klausur, de, .e2)]                // other Halbjahr
        let o = GradeBook.overall(data, halbjahr: .q11)!
        XCTAssertEqual(o.exact, 11.5, accuracy: 1e-9) // (10 + 13) / 2, Physik has no grades and is left out
        XCTAssertEqual(o.points, 12)
        XCTAssertEqual(o.count, 2)
        XCTAssertEqual(GradeBook.overall(data, halbjahr: .e2)?.points, 3)
        XCTAssertNil(GradeBook.overall(data, halbjahr: .q22))
    }

    func testInvalidPointsAreClampedOrRejected() {
        XCTAssertEqual(Grade(subjectID: ma.id, points: 17, kind: .klausur, date: day, halbjahr: .q11).points, 15)
        XCTAssertEqual(Grade(subjectID: ma.id, points: -3, kind: .klausur, date: day, halbjahr: .q11).points, 0)
        var grade = g(10, .klausur)
        grade.points = 99
        XCTAssertEqual(grade.points, 15)
        XCTAssertFalse(GradeScale.isValid(16))
        XCTAssertTrue(GradeScale.isValid(0))

        var data = AppData(subjects: [ma])
        XCTAssertTrue(data.upsertGrade(g(11, .muendlich)))
        // A grade for a subject that does not exist is rejected.
        XCTAssertFalse(data.upsertGrade(g(11, .muendlich, de)))
        XCTAssertEqual(data.grades.count, 1)
        // Editing replaces; removing removes.
        var edited = data.grades[0]
        edited.points = 4
        XCTAssertTrue(data.upsertGrade(edited))
        XCTAssertEqual(data.grades.map(\.points), [4])
        data.removeGrade(edited.id)
        XCTAssertTrue(data.grades.isEmpty)
    }

    func testDecodingClampsAndToleratesUnknownValues() throws {
        let json = """
        {"id":"\(UUID().uuidString)","subjectID":"\(ma.id.uuidString)","points":20,"kind":"projekt","date":0,"halbjahr":"Q3.7"}
        """
        let grade = try JSONDecoder().decode(Grade.self, from: Data(json.utf8))
        XCTAssertEqual(grade.points, 15)
        XCTAssertEqual(grade.kind, .sonstige)
        XCTAssertEqual(grade.halbjahr, .q11)
        XCTAssertEqual(grade.title, "")
    }

    func testOldFilesWithoutGradesStillLoad() throws {
        // A file as run 4 wrote it: no grades, no writtenWeight, no course.
        let subjectID = UUID()
        let json = """
        {"subjects":[{"id":"\(subjectID.uuidString)","name":"Mathe","short":"MA","colorIndex":0,"aliases":[]}],
         "deadlines":[{"id":"\(UUID().uuidString)","subjectID":"\(subjectID.uuidString)","title":"Klausur","kind":"klausur",
                       "due":0,"allDay":false,"done":false,"source":"calendar","externalID":"x","addedAt":0}],
         "notes":[],"messages":[],"allowance":{"limit":15,"day":"","used":0}}
        """
        let data = try AppData.decode(Data(json.utf8))
        XCTAssertEqual(data.subjects.count, 1)
        XCTAssertNil(data.subjects[0].writtenWeight)
        XCTAssertEqual(data.deadlines.count, 1)
        XCTAssertNil(data.deadlines[0].course)
        XCTAssertTrue(data.grades.isEmpty)
    }

    func testOneBrokenGradeDoesNotLoseTheFile() {
        let good = g(12, .klausur)
        var data = AppData(subjects: [ma], grades: [good])
        var text = String(decoding: data.encoded(), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"grades\":[", with: "\"grades\":[{\"points\":\"zwölf\"},")
        data = try! AppData.decode(Data(text.utf8))
        XCTAssertEqual(data.subjects.count, 1)
        XCTAssertEqual(data.grades, [good])
    }

    func testRoundTripKeepsGradesAndWeight() {
        var s = ma
        s.writtenWeight = GradeWeighting.written2to1.writtenShare
        let data = AppData(subjects: [s], grades: [g(9, .klausur, s, title: "Analysis")])
        XCTAssertEqual(try AppData.decode(data.encoded()), data)
    }

    func testCurrentHalbjahrAndLists() {
        var data = AppData(subjects: [ma, de])
        data.grades = [g(8, .klausur, ma, .e2, daysAgo: 200), g(11, .muendlich, de, .q11, daysAgo: 20),
                       g(9, .klausur, ma, .q11, daysAgo: 5), g(12, .sonstige, ma, .q11, daysAgo: 30)]
        XCTAssertEqual(GradeBook.currentHalbjahr(data), .q11)
        // An old E2 grade entered today does not move the current Halbjahr back.
        data.grades.append(g(14, .muendlich, ma, .e2, daysAgo: 0))
        XCTAssertEqual(GradeBook.currentHalbjahr(data), .q11)
        XCTAssertEqual(GradeBook.grades(data, subjectID: ma.id, halbjahr: .q11).map(\.points), [9, 12]) // newest first
        XCTAssertEqual(GradeBook.halbjahre(data, subjectID: ma.id), [.e2, .q11])
        XCTAssertTrue(Halbjahr.e1 < Halbjahr.q22)
    }

    func testSuggestedHalbjahrAndSides() {
        let cal = Schedule.germanCalendar(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        let march = cal.date(from: DateComponents(year: 2027, month: 3, day: 1))!
        let october = cal.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        let january = cal.date(from: DateComponents(year: 2027, month: 1, day: 20))!
        XCTAssertEqual(GradeBook.suggestedHalbjahr(AppData(), now: march, calendar: cal), .q12)
        XCTAssertEqual(GradeBook.suggestedHalbjahr(AppData(), now: october, calendar: cal), .q11)
        XCTAssertEqual(GradeBook.suggestedHalbjahr(AppData(), now: january, calendar: cal), .q11)
        let data = AppData(subjects: [ma], grades: [g(9, .klausur, ma, .q21)])
        XCTAssertEqual(GradeBook.suggestedHalbjahr(data, now: march, calendar: cal), .q21)

        let s = GradeBook.sides([g(9, .klausur), g(12, .muendlich), g(7, .sonstige)])
        XCTAssertEqual(s.written, 9)
        XCTAssertEqual(s.other!, 9.5, accuracy: 1e-9)
        XCTAssertNil(GradeBook.sides([g(9, .klausur)]).other)
    }

    func testWeightingPresets() {
        XCTAssertEqual(GradeWeighting.allCases.map(\.label), ["1:1", "2:1", "1:2", "3:1", "1:3", "nur Klausuren", "nur mündlich"])
        XCTAssertEqual(GradeWeighting.nearest(to: 0.66), .written2to1)
        XCTAssertEqual(GradeWeighting.nearest(to: 0.7), .written2to1)
        XCTAssertEqual(GradeWeighting.nearest(to: 0.9), .onlyWritten)
        // 2:1 with Klausur 6 and mündlich 12: (2·6 + 12) / 3 = 8.
        let grades = [g(6, .klausur), g(12, .muendlich)]
        XCTAssertEqual(GradeBook.average(grades, subjectID: ma.id, halbjahr: .q11,
                                         writtenShare: GradeWeighting.written2to1.writtenShare)!.exact, 8, accuracy: 1e-9)
        // "nur Klausuren" without any Klausur still gives the mündlich average rather than nothing.
        XCTAssertEqual(GradeBook.average([g(12, .muendlich)], subjectID: ma.id, halbjahr: .q11, writtenShare: 1)!.points, 12)
    }

    func testOldIntegerWeightStillLoads() throws {
        let json = """
        {"id":"\(UUID().uuidString)","name":"Mathe","short":"MA","colorIndex":0,"aliases":[],"writtenWeight":60}
        """
        let s = try JSONDecoder().decode(Subject.self, from: Data(json.utf8))
        XCTAssertEqual(GradeBook.writtenShare(s), 0.6, accuracy: 1e-9)
    }

    func testNewGradeDefaults() {
        let cal = Schedule.germanCalendar(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        var data = AppData(subjects: [ma, de])
        // First grade: 10 Punkte, Klausur, today.
        var fresh = GradeBook.newGrade(for: ma.id, halbjahr: .q11, in: data, now: now, calendar: cal)
        XCTAssertEqual(fresh.points, 10)
        XCTAssertEqual(fresh.kind, .klausur)
        XCTAssertEqual(fresh.date, now)
        // Then the points and kind entered last in that subject.
        data.grades = [Grade(subjectID: ma.id, points: 13, kind: .muendlich, date: now, halbjahr: .q11),
                       Grade(subjectID: de.id, points: 4, kind: .klausur, date: now, halbjahr: .q11)]
        fresh = GradeBook.newGrade(for: ma.id, halbjahr: .q11, in: data, now: now, calendar: cal)
        XCTAssertEqual(fresh.points, 13)
        XCTAssertEqual(fresh.kind, .muendlich)
        // In an earlier Halbjahr without grades: half a year back per step (E2 → June, E1 → December a year before).
        let e2 = GradeBook.newGrade(for: ma.id, halbjahr: .e2, in: data, now: now, calendar: cal)
        XCTAssertEqual(cal.component(.month, from: e2.date), 6)
        XCTAssertEqual(cal.component(.year, from: e2.date), 2026)
        let e1 = GradeBook.defaultDate(for: .e1, in: data, now: now, calendar: cal)
        XCTAssertEqual(cal.component(.year, from: e1), 2025)
        // With grades already there: the newest of them.
        let old = cal.date(from: DateComponents(year: 2026, month: 3, day: 4))!
        data.grades.append(Grade(subjectID: de.id, points: 9, kind: .klausur, date: old, halbjahr: .e2))
        XCTAssertEqual(GradeBook.defaultDate(for: .e2, in: data, now: now, calendar: cal), old)
        // The current or a later Halbjahr: today.
        XCTAssertEqual(GradeBook.defaultDate(for: .q12, in: data, now: now, calendar: cal), now)
    }

    func testRemovingASubjectRemovesItsGrades() {
        var data = AppData(subjects: [ma, de], grades: [g(9, .klausur, ma), g(10, .klausur, de)])
        data.removeSubject(ma.id)
        XCTAssertEqual(data.grades.map(\.subjectID), [de.id])
    }

    func testSampleHasUnevenGrades() {
        let data = SampleData.make(now: day)
        XCTAssertGreaterThanOrEqual(Set(data.grades.map(\.subjectID)).count, 2)
        XCTAssertGreaterThan(Set(data.grades.map(\.points)).count, 4)
        let hj = GradeBook.currentHalbjahr(data)!
        XCTAssertNotNil(GradeBook.overall(data, halbjahr: hj))
    }

    func testSampleGradeDatesFitTheirHalbjahr() {
        let cal = Schedule.germanCalendar()
        let firstHalves: Set<Halbjahr> = [.e1, .q11, .q21]
        for month in 1...12 {
            for dayOfMonth in [1, 15, 28] {
                let now = cal.date(from: DateComponents(year: 2027, month: month, day: dayOfMonth, hour: 12))!
                let data = SampleData.make(now: now, calendar: cal)
                XCTAssertEqual(GradeBook.currentHalbjahr(data), (2...7).contains(month) ? .q12 : .q11)
                for g in data.grades {
                    XCTAssertLessThanOrEqual(g.date, now, "\(g.title) in the future")
                    let m = cal.component(.month, from: g.date)
                    let inFirstHalf = m >= 8 || m == 1
                    XCTAssertEqual(inFirstHalf, firstHalves.contains(g.halbjahr), "\(g.title) \(g.halbjahr) on \(g.date), now \(now)")
                }
                // Hessen wording only: no BW terms.
                let titles = data.deadlines.map(\.title).joined(separator: " ")
                XCTAssertFalse(titles.contains("GFS") || titles.contains("Seminarkurs"))
            }
        }
    }
}

private extension GradesTests {
    func g(_ points: Int, _ kind: GradeKind, _ s: Subject, title: String) -> Grade {
        Grade(subjectID: s.id, points: points, kind: kind, title: title, date: day, halbjahr: .q11)
    }
}
