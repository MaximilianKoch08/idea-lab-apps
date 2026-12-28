import XCTest
@testable import FaecherCore

final class ExamGoalTests: XCTestCase {
    var ma = Subject(name: "Mathe LK")

    func g(_ points: Int, _ kind: GradeKind, _ h: Halbjahr = .q11) -> Grade {
        Grade(subjectID: ma.id, points: points, kind: kind, date: Date(timeIntervalSince1970: 1_797_850_000), halbjahr: h)
    }

    func goal(_ goal: Int, _ grades: [Grade]) -> GradeBook.ExamGoal? {
        GradeBook.examGoal(AppData(subjects: [ma], grades: grades), subject: ma, halbjahr: .q11, goal: goal)
    }

    func testNeededPoints() {
        // Klausur 9, mündlich 10, 1:1. For 11: (9 + p) / 2 has to reach 11, so 13.
        let grades = [g(9, .klausur), g(10, .muendlich)]
        XCTAssertEqual(goal(11, grades), .needs(13))
        XCTAssertEqual(goal(10, grades), .needs(9))
        XCTAssertEqual(goal(12, grades), .outOfReach(best: 11))
        XCTAssertEqual(goal(7, grades), .safe)
    }

    func testFirstKlausurNextToMuendlich() {
        // Only mündlich so far: the first Klausur brings its whole half.
        XCTAssertEqual(goal(10, [g(12, .muendlich)]), .needs(7))
        XCTAssertEqual(goal(14, [g(12, .muendlich)]), .needs(15))
    }

    func testWeightingAndOtherHalbjahre() {
        ma.writtenWeight = GradeWeighting.written2to1.writtenShare
        // 2/3 · (6 + p)/2 + 1/3 · 9 ≥ 8.5 → p ≥ 10.5. The E2 grade must not count.
        XCTAssertEqual(goal(9, [g(6, .klausur), g(9, .muendlich), g(15, .klausur, .e2)]), .needs(11))
        ma.writtenWeight = 0
        XCTAssertNil(goal(9, [g(6, .klausur), g(9, .muendlich)]))
        // "Nur mündlich" without mündliche Noten: the Klausuren count alone.
        XCTAssertEqual(goal(9, [g(6, .klausur)]), .needs(11))
    }

    func testNothingToWorkWith() {
        XCTAssertNil(goal(9, []))
        XCTAssertNil(goal(9, [g(9, .klausur, .e2)]))
    }

    /// One point less must miss the goal, for every goal and a spread of grades.
    func testAgreesWithTheHalbjahrResult() {
        for w in GradeWeighting.allCases where w != .onlyOther {
            ma.writtenWeight = w.writtenShare
            for k in stride(from: 0, through: 15, by: 3) {
                for m in stride(from: 0, through: 15, by: 4) {
                    let grades = [g(k, .klausur), g(m, .muendlich)]
                    func result(_ p: Int) -> Int {
                        GradeBook.average(AppData(subjects: [ma], grades: grades + [g(p, .klausur)]), subject: ma, halbjahr: .q11)!.points
                    }
                    for target in 1...15 {
                        switch goal(target, grades)! {
                        case let .needs(p):
                            XCTAssertGreaterThanOrEqual(result(p), target)
                            XCTAssertLessThan(result(p - 1), target)
                        case .safe: XCTAssertGreaterThanOrEqual(result(0), target)
                        case let .outOfReach(best):
                            XCTAssertLessThan(best, target)
                            XCTAssertEqual(result(15), best)
                        }
                    }
                }
            }
        }
    }

    func testTexts() {
        XCTAssertEqual(GradeBook.examGoalText(.needs(13)), "Dafür brauchst du mindestens 13 Punkte (Note\u{00A0}1-).")
        XCTAssertEqual(GradeBook.examGoalText(.needs(1)), "Dafür brauchst du mindestens 1 Punkt (Note\u{00A0}5-).")
        XCTAssertEqual(GradeBook.examGoalText(.needs(15)), "Dafür brauchst du 15 Punkte (Note\u{00A0}1+).")
        XCTAssertEqual(GradeBook.examGoalText(.outOfReach(best: 11)), "Das reicht mit einer Klausur nicht mehr. Mit 15 Punkten kommst du auf 11.")
    }

    func testStartHint() {
        XCTAssertEqual(Bundesland.startHint(nil), "Damit die Halbjahre bei deinen Noten heißen wie an deiner Schule.")
        XCTAssertEqual(Bundesland.startHint(.bayern), "Deine Halbjahre heißen 12/1 bis 13/2.")
        // No promise for a Land whose names the app does not know yet.
        XCTAssertEqual(Bundesland.startHint(.berlin), "Die Halbjahre heißen in der App E1 bis Q2.2.")
    }
}
