import XCTest
@testable import FaecherCore

final class LaenderTests: XCTestCase {
    let ma = Subject(name: "Mathe LK")
    let day = Date(timeIntervalSince1970: 1_797_850_000)

    func g(_ points: Int, _ hj: Halbjahr) -> Grade {
        Grade(subjectID: ma.id, points: points, kind: .klausur, date: day, halbjahr: hj)
    }

    func labels(_ s: HalbjahrScheme) -> [String] { s.halbjahre.map(s.label) }

    func testSchemeNames() {
        XCTAssertEqual(labels(Bundesland.hessen.scheme), ["E1", "E2", "Q1", "Q2", "Q3", "Q4"])
        XCTAssertEqual(labels(Bundesland.nordrheinWestfalen.scheme), ["EF.1", "EF.2", "Q1.1", "Q1.2", "Q2.1", "Q2.2"])
        XCTAssertEqual(labels(Bundesland.bayern.scheme), ["12/1", "12/2", "13/1", "13/2"])
        XCTAssertEqual(labels(Bundesland.badenWuerttemberg.scheme), ["J1.1", "J1.2", "J2.1", "J2.2"])
        XCTAssertEqual(labels(Bundesland.niedersachsen.scheme), ["E1", "E2", "Q1.1", "Q1.2", "Q2.1", "Q2.2"])
        XCTAssertEqual(Bundesland.berlin.scheme, .generic)
        XCTAssertEqual(AppData().halbjahrScheme, .generic)
        // Slots outside a scheme keep their generic name (E2 grades of a student who then picked Bayern).
        XCTAssertEqual(HalbjahrScheme.bayern.label(.e2), "E2")
        // Points → Note does not depend on the Land.
        XCTAssertEqual(GradeScale.note(for: 10), "2-")
        XCTAssertEqual(Bundesland.allCases.count, 16)
        XCTAssertEqual(Set(Bundesland.allCases.map(\.name)).count, 16)
    }

    func testOldFileWithoutLandLoadsWithGenericNames() throws {
        // A file as run 7 wrote it: schema 2, grades under the generic names, no bundesland.
        let json = """
        {"schemaVersion":2,"subjects":[{"id":"\(ma.id.uuidString)","name":"Mathe","short":"MA","colorIndex":0,"aliases":[]}],
         "deadlines":[],"notes":[],"messages":[],"allowance":{"limit":15,"day":"","used":0},"answersWithAppleModel":false,
         "grades":[{"id":"\(UUID().uuidString)","subjectID":"\(ma.id.uuidString)","points":9,"kind":"klausur","date":0,"halbjahr":"E2"},
                   {"id":"\(UUID().uuidString)","subjectID":"\(ma.id.uuidString)","points":12,"kind":"muendlich","date":0,"halbjahr":"Q1.2"}]}
        """
        let data = try AppData.decode(Data(json.utf8))
        XCTAssertNil(data.bundesland)
        XCTAssertEqual(data.halbjahrScheme, .generic)
        XCTAssertEqual(data.grades.map(\.halbjahr), [.e2, .q12])
        XCTAssertEqual(GradeBook.currentHalbjahr(data), .q12)
    }

    func testChoosingALandKeepsWhatIsStored() throws {
        var data = AppData(subjects: [ma], grades: [g(9, .e2), g(12, .q11), g(7, .q22)])
        let before = data.grades
        XCTAssertFalse(String(decoding: data.encoded(), as: UTF8.self).contains("bundesland"))
        data.bundesland = .hessen
        let text = String(decoding: data.encoded(), as: UTF8.self)
        XCTAssertTrue(text.contains("\"bundesland\":\"HE\""))
        XCTAssertTrue(text.contains("\"halbjahr\":\"Q1.1\""))     // still the generic slot, readable by older builds
        XCTAssertFalse(text.contains("\"halbjahr\":\"Q1\""))
        let back = try AppData.decode(data.encoded())
        XCTAssertEqual(back, data)
        XCTAssertEqual(back.grades, before)
        XCTAssertEqual(back.halbjahrScheme.label(.q22), "Q4")
        // Switching the Land again changes names only.
        data.bundesland = .bayern
        XCTAssertEqual(data.grades, before)
        XCTAssertEqual(GradeBook.average(data, subject: ma, halbjahr: .q11)?.points, 12)
        data.bundesland = nil
        XCTAssertEqual(try AppData.decode(data.encoded()).bundesland, nil)
    }

    func testUnknownLandReadsAsNotChosen() throws {
        for value in ["\"XX\"", "5", "null"] {
            let json = """
            {"subjects":[{"id":"\(ma.id.uuidString)","name":"Mathe","short":"MA","colorIndex":0,"aliases":[]}],
             "bundesland":\(value),
             "grades":[{"id":"\(UUID().uuidString)","subjectID":"\(ma.id.uuidString)","points":9,"kind":"klausur","date":0,"halbjahr":"Q2.1"}]}
            """
            let data = try AppData.decode(Data(json.utf8))
            XCTAssertNil(data.bundesland, value)
            XCTAssertEqual(data.grades.map(\.halbjahr), [.q21], value)
        }
    }

    func testSchoolNamesInAFileMapToTheirSlot() throws {
        let cases: [(String, Halbjahr)] = [("EF.1", .e1), ("EF/2", .e2), ("13/1", .q21), (" 13/2 ", .q22), ("J1.2", .q12),
                                           ("j2.1", .q21), ("Q3", .q21), ("Q4", .q22), ("Q1", .q11), ("Q2.2", .q22)]
        for (raw, slot) in cases {
            XCTAssertEqual(Halbjahr(stored: raw), slot, raw)
            let json = """
            {"id":"\(UUID().uuidString)","subjectID":"\(ma.id.uuidString)","points":9,"kind":"klausur","date":0,"halbjahr":"\(raw)"}
            """
            XCTAssertEqual(try JSONDecoder().decode(Grade.self, from: Data(json.utf8)).halbjahr, slot, raw)
        }
        // Ambiguous (Hessen: 2nd Halbjahr, NRW: 2nd year) or unknown: not guessed; the grade falls back to Q1.1.
        XCTAssertNil(Halbjahr(stored: "Q2"))
        XCTAssertNil(Halbjahr(stored: "12/1"))      // G9 Bayern: first Q year; G8 Bayern / BW: second
        XCTAssertNil(Halbjahr(stored: "11/1"))
        XCTAssertNil(Halbjahr(stored: ""))
    }

    func testPickerKeepsHalbjahreThatHoldGrades() {
        var data = AppData(subjects: [ma], grades: [g(9, .e2)], bundesland: .bayern)
        XCTAssertEqual(GradeBook.pickableHalbjahre(data), [.e2, .q11, .q12, .q21, .q22])
        XCTAssertEqual(GradeBook.pickableHalbjahre(data, selected: .e1), [.e1, .e2, .q11, .q12, .q21, .q22])
        data.grades = []
        XCTAssertEqual(GradeBook.pickableHalbjahre(data), [.q11, .q12, .q21, .q22])
        data.bundesland = nil
        XCTAssertEqual(GradeBook.pickableHalbjahre(data), Halbjahr.allCases)
    }

    func testCurrentHalbjahrPerLand() {
        let cal = Schedule.germanCalendar()
        let march = cal.date(from: DateComponents(year: 2027, month: 3, day: 10))!
        let october = cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!
        for land in Bundesland.allCases {
            let data = AppData(bundesland: land)
            let spring = GradeBook.suggestedHalbjahr(data, now: march, calendar: cal)
            let autumn = GradeBook.suggestedHalbjahr(data, now: october, calendar: cal)
            XCTAssertEqual(spring, .q12, land.name)
            XCTAssertEqual(autumn, .q11, land.name)
            XCTAssertTrue(land.scheme.halbjahre.contains(spring) && land.scheme.halbjahre.contains(autumn), land.name)
        }
        XCTAssertEqual(HalbjahrScheme.bayern.label(GradeBook.suggestedHalbjahr(AppData(bundesland: .bayern), now: march, calendar: cal)), "12/2")
        XCTAssertEqual(HalbjahrScheme.hessen.label(GradeBook.suggestedHalbjahr(AppData(bundesland: .hessen), now: october, calendar: cal)), "Q1")
        // With grades: the highest Halbjahr that has some, in every Land (also one the Land doesn't offer).
        let bavarian = AppData(subjects: [ma], grades: [g(9, .e2)], bundesland: .bayern)
        XCTAssertEqual(GradeBook.suggestedHalbjahr(bavarian, now: march, calendar: cal), .e2)
        let hessian = AppData(subjects: [ma], grades: [g(9, .q11), g(11, .q21)], bundesland: .hessen)
        XCTAssertEqual(hessian.halbjahrScheme.label(GradeBook.currentHalbjahr(hessian)!), "Q3")
    }

    func testPickerFooter() {
        XCTAssertEqual(Bundesland.pickerFooter(.bayern), "In Bayern heißen die Halbjahre 12/1 bis 13/2. Eingetragene Noten bleiben, wie sie sind.")
        XCTAssertEqual(Bundesland.pickerFooter(.hessen), "In Hessen heißen die Halbjahre E1 bis Q4. Eingetragene Noten bleiben, wie sie sind.")
        XCTAssertEqual(Bundesland.pickerFooter(.niedersachsen),
                       "Für Niedersachsen kennt die App die Namen der Halbjahre noch nicht; sie heißen hier E1 bis Q2.2.")
        XCTAssertEqual(Bundesland.pickerFooter(nil), "Wähle dein Bundesland: In Baden-Württemberg, Bayern, Hessen und "
                       + "Nordrhein-Westfalen heißen die Halbjahre dann wie an der Schule. Eingetragene Noten bleiben, wie sie sind.")
    }

    func testSampleIsHessian() {
        let data = SampleData.make(now: day)
        XCTAssertEqual(data.bundesland, .hessen)
        XCTAssertTrue(data.grades.allSatisfy { data.halbjahrScheme.halbjahre.contains($0.halbjahr) })
    }
}
