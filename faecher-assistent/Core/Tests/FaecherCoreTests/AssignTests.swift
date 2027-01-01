import XCTest
@testable import FaecherCore

final class AssignTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_797_850_000)

    func event(_ title: String, uid: String, course: String? = nil, inDays: Double = 3) -> CalendarEvent {
        CalendarEvent(uid: uid, summary: title, description: "", categories: course.map { [$0] } ?? [],
                      start: now.addingTimeInterval(inDays * 86400), allDay: false)
    }

    func testImportKeepsTheCourse() {
        var deadlines: [Deadline] = []
        _ = CalendarImporter().merge([event("Exposé hochladen", uid: "a", course: "SK-Q1-Hen")], into: &deadlines,
                                     subjects: [], now: now)
        XCTAssertEqual(deadlines.first?.course, "SK-Q1-Hen")
        // An earlier import without course picks it up on the next import.
        deadlines[0].course = nil
        _ = CalendarImporter().merge([event("Exposé hochladen", uid: "a", course: "SK-Q1-Hen")], into: &deadlines,
                                     subjects: [], now: now)
        XCTAssertEqual(deadlines.first?.course, "SK-Q1-Hen")
    }

    func testCourseHint() {
        func d(_ title: String, course: String? = nil, source: DeadlineSource = .calendar) -> Deadline {
            Deadline(subjectID: nil, title: title, kind: .abgabe, due: now, source: source, course: course)
        }
        XCTAssertEqual(AppData.courseHint(for: d("Exposé", course: "SK-Q1-Hen")), "SK-Q1-Hen")
        XCTAssertEqual(AppData.courseHint(for: d("M-LK1: Abgabe Blatt 5")), "M-LK1")
        XCTAssertEqual(AppData.courseHint(for: d("Ph-GK2 – Protokoll")), "Ph-GK2")
        XCTAssertNil(AppData.courseHint(for: d("NaWi – Protokoll")))         // no digit or hyphen: could be any word
        // School-wide notices and year groups are never learned.
        XCTAssertNil(AppData.courseHint(for: d("Erinnerung: Elternabend")))
        XCTAssertNil(AppData.courseHint(for: d("Info: Wandertag")))
        XCTAssertNil(AppData.courseHint(for: d("Q1: Kursfahrt")))
        XCTAssertNil(AppData.courseHint(for: d("Q1-LK: Klausurplan")))       // only stop words
        XCTAssertNil(AppData.courseHint(for: d("E2-1: Wahl")))               // stop word and number
        XCTAssertNil(AppData.courseHint(for: d("M1: Blatt")))                // shorter than 3
        XCTAssertNil(AppData.courseHint(for: d("x", course: "Jahrgang 12")))
        XCTAssertNil(AppData.courseHint(for: d("x", course: "Stufe Q1")))
        XCTAssertNil(AppData.courseHint(for: d("x", course: "Vertretung")))
        XCTAssertNil(AppData.courseHint(for: d("x", course: "Q2")))
        XCTAssertNil(AppData.courseHint(for: d("x", course: "LK")))
        XCTAssertEqual(AppData.courseHint(for: d("x", course: "Q1 Bio LK Sto")), "Q1 Bio LK Sto")
        XCTAssertNil(AppData.courseHint(for: d("Abgabe: Blatt 5")))          // a kind, not a course
        XCTAssertNil(AppData.courseHint(for: d("Exkursion zum Landtag")))    // nothing to remember
        XCTAssertNil(AppData.courseHint(for: d("Bitte lesen: Kapitel 3")))   // "Bitte lesen" is a sentence
        XCTAssertNil(AppData.courseHint(for: d("SK: x", course: nil, source: .manual)))
    }

    func testRememberAddsAliasAndFutureImportsMatch() {
        let sk = Subject(name: "Seminarkurs")
        var data = AppData(subjects: [sk, Subject(name: "Physik")])
        _ = CalendarImporter().merge([event("Exposé hochladen", uid: "a", course: "Q1-Sem-Hen"),
                                      event("Gliederung abgeben", uid: "b", course: "Q1-Sem-Hen", inDays: 5),
                                      event("Kolloquium", uid: "c", course: "Ethik-Hen", inDays: 6)],
                                     into: &data.deadlines, subjects: data.subjects, now: now)
        XCTAssertTrue(data.deadlines.allSatisfy { $0.subjectID == nil })

        let first = data.deadlines.first { $0.externalID == "a" }!
        let others = data.assign(first.id, to: sk.id, rememberCourse: true)
        XCTAssertEqual(others, 1) // "Gliederung abgeben" from the same course
        XCTAssertEqual(data.subjects[0].aliases, ["Q1-Sem-Hen"])
        XCTAssertEqual(data.deadlines.first { $0.externalID == "b" }?.subjectID, sk.id)
        XCTAssertNil(data.deadlines.first { $0.externalID == "c" }?.subjectID)

        // Remembering twice adds no duplicate alias.
        _ = data.assign(first.id, to: sk.id, rememberCourse: true)
        XCTAssertEqual(data.subjects[0].aliases, ["Q1-Sem-Hen"])

        // The next import matches the course by itself, punctuation and all.
        _ = CalendarImporter().merge([event("Abschlusspräsentation", uid: "d", course: "Q1-Sem-Hen", inDays: 9)],
                                     into: &data.deadlines, subjects: data.subjects, now: now)
        XCTAssertEqual(data.deadlines.first { $0.externalID == "d" }?.subjectID, sk.id)
    }

    func testWithoutRememberOnlyThisOne() {
        let sk = Subject(name: "Seminarkurs")
        var data = AppData(subjects: [sk])
        _ = CalendarImporter().merge([event("Exposé", uid: "a", course: "SK-7"), event("Gliederung", uid: "b", course: "SK-7")],
                                     into: &data.deadlines, subjects: data.subjects, now: now)
        XCTAssertEqual(data.assign(data.deadlines[0].id, to: sk.id, rememberCourse: false), 0)
        XCTAssertTrue(data.subjects[0].aliases.isEmpty)
        XCTAssertNil(data.deadlines[1].subjectID)
        // Choosing "Fach wählen" (nil) again clears it and remembers nothing.
        XCTAssertEqual(data.assign(data.deadlines[0].id, to: nil, rememberCourse: true), 0)
        XCTAssertNil(data.deadlines[0].subjectID)
    }

    func testPunctuatedAndMultiWordAliasesMatchAsWordRuns() {
        let ma = Subject(name: "Mathe LK", aliases: ["M-LK1"])
        let importer = CalendarImporter()
        XCTAssertEqual(importer.match(event("M-LK1: Blatt 5", uid: "x"), subjects: [ma])?.id, ma.id)
        XCTAssertEqual(importer.match(event("Abgabe", uid: "y", course: "m lk1"), subjects: [ma])?.id, ma.id)
        XCTAssertNil(importer.match(event("M-LK12 Blatt", uid: "z"), subjects: [Subject(name: "Physik", aliases: ["M-LK1"])]))
        // "Mathe LK" as a run of words also matches "Mathe-LK".
        XCTAssertEqual(importer.match(event("Klausur Mathe-LK", uid: "w"), subjects: [ma])?.id, ma.id)
    }

    func testPreviewCountAndUndo() {
        let sk = Subject(name: "Seminarkurs")
        let ph = Subject(name: "Physik")
        var data = AppData(subjects: [sk, ph])
        _ = CalendarImporter().merge([event("Exposé", uid: "a", course: "Q1-Sem-Hen"),
                                      event("Gliederung", uid: "b", course: "Q1-Sem-Hen"),
                                      event("Q1-Sem-Hen: Abgabe Literaturliste", uid: "c"),
                                      event("Wandertag", uid: "d")],
                                     into: &data.deadlines, subjects: data.subjects, now: now)
        let a = data.deadlines.first { $0.externalID == "a" }!.id
        XCTAssertEqual(data.alsoAssignedCount(for: a), 2)
        XCTAssertEqual(data.alsoAssignedCount(for: data.deadlines.first { $0.externalID == "d" }!.id), 0)

        XCTAssertEqual(data.assign(a, to: ph.id, rememberCourse: true), 2) // wrong subject by mistake
        XCTAssertEqual(data.subjects[1].aliases, ["Q1-Sem-Hen"])
        // Change of mind: the alias goes, and the two pulled along are "ohne Fach" again.
        data.assign(a, to: nil, rememberCourse: false)
        XCTAssertTrue(data.subjects[1].aliases.isEmpty)
        XCTAssertTrue(data.deadlines.allSatisfy { $0.subjectID == nil })
        XCTAssertTrue(data.deadlines.allSatisfy { $0.learnedAlias == nil && $0.assignedAlongWith == nil })

        // Straight to another subject with "merken": moves alias and the others there.
        XCTAssertEqual(data.assign(a, to: ph.id, rememberCourse: true), 2)
        XCTAssertEqual(data.assign(a, to: sk.id, rememberCourse: true), 2)
        XCTAssertTrue(data.subjects[1].aliases.isEmpty)
        XCTAssertEqual(data.subjects[0].aliases, ["Q1-Sem-Hen"])
        XCTAssertEqual(data.deadlines.filter { $0.subjectID == sk.id }.count, 3)

        // An alias the student had typed in before is not "learned", so un-assigning keeps it.
        var typed = AppData(subjects: [Subject(name: "Seminarkurs", aliases: ["Q1-Sem-Hen"])])
        _ = CalendarImporter().merge([event("Exposé", uid: "x", course: "Q1-SEM-HEN-2")], into: &typed.deadlines,
                                     subjects: typed.subjects, now: now)
        let x = typed.deadlines[0].id
        typed.assign(x, to: typed.subjects[0].id, rememberCourse: true)
        typed.assign(x, to: nil, rememberCourse: false)
        XCTAssertEqual(typed.subjects[0].aliases, ["Q1-Sem-Hen"])
    }
}

final class LoadTests: XCTestCase {
    func testDamagedEntriesAreSkippedNotTheFile() throws {
        let s = Subject(name: "Mathe")
        let good = Deadline(subjectID: s.id, title: "Klausur", kind: .klausur, due: Date(timeIntervalSince1970: 0))
        let note = Note(subjectID: s.id, title: "Kettenregel", body: "äußere mal innere")
        let msg = ChatMessage(subjectID: s.id, role: .student, text: "Frage")
        var text = String(decoding: AppData(subjects: [s], deadlines: [good], notes: [note], messages: [msg]).encoded(), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"deadlines\":[", with: "\"deadlines\":[{\"title\":7},")
        text = text.replacingOccurrences(of: "\"notes\":[", with: "\"notes\":[{\"kaputt\":true},")
        text = text.replacingOccurrences(of: "\"messages\":[", with: "\"messages\":[\"nein\",")
        let data = try AppData.decode(Data(text.utf8))
        XCTAssertEqual(data.subjects, [s])
        XCTAssertEqual(data.deadlines, [good])
        XCTAssertEqual(data.notes, [note])
        XCTAssertEqual(data.messages, [msg])
    }

    func testMissingListsAndSettingsLoadEmpty() throws {
        let data = try AppData.decode(Data(#"{"subjects":[]}"#.utf8))
        XCTAssertEqual(data, AppData())
    }

    func testUnreadableFilesThrow() {
        XCTAssertThrowsError(try AppData.decode(Data("[1,2,3]".utf8)))
        XCTAssertThrowsError(try AppData.decode(Data(#"{"subjects":"nein"}"#.utf8)))
        XCTAssertThrowsError(try AppData.decode(Data(#"{"deadlines":[]}"#.utf8)))
    }

    func testSavesCarryTheSchemaVersionAndTheSetting() throws {
        var data = AppData(subjects: [Subject(name: "Mathe")])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data.encoded()) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, AppData.schemaVersion)
        XCTAssertEqual(json["answersWithAppleModel"] as? Bool, true)
        data.answersWithAppleModel = false
        XCTAssertEqual(try AppData.decode(data.encoded()), data)
        // Files from before: version 1, Apple Intelligence on (the default since 22 Dec).
        XCTAssertEqual(AppData.savedSchemaVersion(Data(#"{"subjects":[]}"#.utf8)), 1)
        XCTAssertEqual(try AppData.open(Data(#"{"subjects":[]}"#.utf8)), .current(AppData()))
    }

    func testNewerFileOpensReadOnlyAndKeepsWhatItCanRead() throws {
        let s = Subject(name: "Mathe")
        var text = String(decoding: AppData(subjects: [s]).encoded(), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"schemaVersion\":\(AppData.schemaVersion)", with: "\"schemaVersion\":\(AppData.schemaVersion + 1)")
        XCTAssertEqual(try AppData.open(Data(text.utf8)), .newer(AppData(subjects: [s]), version: AppData.schemaVersion + 1))
        // Newer and not readable by this build at all: still read-only, never "damaged".
        XCTAssertEqual(try AppData.open(Data(#"{"schemaVersion":900,"subjects":{"neu":true}}"#.utf8)), .newer(AppData(), version: 900))
        // A version that is not a whole number is treated as newer, not as old.
        XCTAssertEqual(AppData.savedSchemaVersion(Data(#"{"schemaVersion":"3","subjects":[]}"#.utf8)), Int.max)
        XCTAssertEqual(AppData.savedSchemaVersion(Data(#"{"schemaVersion":null,"subjects":[]}"#.utf8)), 1)
        // Older or current files that are damaged still throw (the store keeps a copy).
        XCTAssertThrowsError(try AppData.open(Data(#"{"schemaVersion":2,"subjects":"nein"}"#.utf8)))
    }

    func testUnreadableCopyName() {
        let cal = Schedule.germanCalendar(timeZone: TimeZone(identifier: "Europe/Berlin")!)
        let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 9, minute: 5, second: 7))!
        XCTAssertEqual(AppData.unreadableCopyName(at: date, calendar: cal), "faecher-unreadable-20261204-090507.json")
    }
}
