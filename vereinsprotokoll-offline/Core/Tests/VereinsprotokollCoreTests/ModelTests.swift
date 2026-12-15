import XCTest
@testable import VereinsprotokollCore

final class ModelTests: XCTestCase {
    func testClockTimeParsesCommonForms() {
        XCTAssertEqual(ClockTime.parse("19:30"), ClockTime(hour: 19, minute: 30))
        XCTAssertEqual(ClockTime.parse("19.30"), ClockTime(hour: 19, minute: 30))
        XCTAssertEqual(ClockTime.parse("1930"), ClockTime(hour: 19, minute: 30))
        XCTAssertEqual(ClockTime.parse("19 Uhr"), ClockTime(hour: 19, minute: 0))
        XCTAssertEqual(ClockTime.parse(" 7:05 Uhr "), ClockTime(hour: 7, minute: 5))
        XCTAssertNil(ClockTime.parse("25:00"))
        XCTAssertNil(ClockTime.parse("abends"))
        XCTAssertNil(ClockTime.parse(""))
    }

    func testClockTimeTextAndWrapAround() {
        XCTAssertEqual(ClockTime(hour: 9, minute: 5).text, "09:05 Uhr")
        XCTAssertEqual(ClockTime(hour: 23, minute: 50).adding(minutes: 25), ClockTime(hour: 0, minute: 15))
        XCTAssertTrue(ClockTime(hour: 19, minute: 0) < ClockTime(hour: 21, minute: 4))
    }

    func testSuggestedEndRoundsRecordingUpToTheMinute() {
        var m = Meeting(date: Date(), beginn: ClockTime(hour: 19, minute: 2))
        XCTAssertNil(m.suggestedEnde)
        m.recording = RecordingInfo(fileName: "a.m4a", startedAt: Date(), duration: 7342)
        XCTAssertEqual(m.suggestedEnde, ClockTime(hour: 21, minute: 5))
    }

    func testRenumberAgendaAfterMoving() {
        var m = Meeting(date: Date())
        m.addAgendaItem(title: "Begrüßung")
        m.addAgendaItem(title: "Kassenbericht")
        m.addAgendaItem(title: "Verschiedenes")
        m.agenda.swapAt(0, 2)
        m.renumberAgenda()
        XCTAssertEqual(m.agenda.map(\.number), [1, 2, 3])
        XCTAssertEqual(m.agenda[0].title, "Verschiedenes")
        XCTAssertEqual(m.agenda[0].label, "TOP 1")
    }

    func testMeetingRoundTripsThroughJSON() throws {
        let m = SampleData.meeting(stage: .fertig)
        let data = try AppData(meetings: [m], settings: SampleData.settings).encoded()
        let back = try AppData.decode(data)
        XCTAssertEqual(back.meetings.first, m)
        XCTAssertEqual(back.settings, SampleData.settings)
    }

    func testOldOrPartialJSONGetsDefaults() throws {
        let json = """
        {"meetings":[{"vereinName":"TSV Eiche","kind":"vorstandssitzung","date":"2026-05-04T16:00:00Z",
          "agenda":[{"number":1,"title":"Platzwart","resolutions":[{"antragstext":"X","kind":"gibtsnicht"}]}],
          "rules":{"quorum":{"kind":"prozent","value":30}}}]}
        """
        let data = try AppData.decode(Data(json.utf8))
        let m = try XCTUnwrap(data.meetings.first)
        XCTAssertEqual(m.vereinName, "TSV Eiche")
        XCTAssertEqual(m.kind, .vorstandssitzung)
        XCTAssertEqual(m.agenda.first?.resolutions.first?.kind, .einfach, "unknown kind falls back")
        XCTAssertEqual(m.agenda.first?.resolutions.first?.votes, .offen)
        XCTAssertEqual(m.rules.quorum, .prozent(30))
        XCTAssertEqual(m.rules.satzungsaenderung, .bgbSatzungsaenderung)
        XCTAssertEqual(m.transcriptionState, .keine)
        XCTAssertEqual(data.settings, AppSettings())
    }

    func testOneBrokenMeetingDoesNotLoseTheOthers() throws {
        let json = """
        {"meetings":[{"vereinName":"A","date":"2026-01-01T10:00:00Z"}, 42, {"vereinName":"B","date":"2026-02-01T10:00:00Z"}]}
        """
        let data = try AppData.decode(Data(json.utf8))
        XCTAssertEqual(data.meetings.map(\.vereinName), ["A", "B"])
    }

    func testSettingsCopyRulesIntoNewMeetings() {
        var s = SampleData.settings
        s.mitglieder.quorum = .prozent(25)
        s.vorstandQuorum = .mindestens(3)
        let mv = s.newMeeting(kind: .jahreshauptversammlung, date: Date())
        XCTAssertEqual(mv.rules.quorum, .prozent(25))
        XCTAssertEqual(mv.vereinName, "Kleingartenverein Am Mühlbach e.V.")
        XCTAssertEqual(mv.protokollfuehrung, "Monika Seidel")
        let board = s.newMeeting(kind: .vorstandssitzung, date: Date())
        XCTAssertEqual(board.rules.quorum, .mindestens(3))
        XCTAssertEqual(board.rules.satzungsaenderung, s.mitglieder.satzungsaenderung)
    }

    func testMeetingKindWording() {
        XCTAssertEqual(MeetingKind.ausserordentlicheMitgliederversammlung.protocolTitle,
                       "Protokoll der außerordentlichen Mitgliederversammlung")
        XCTAssertEqual(MeetingKind.jahreshauptversammlung.protocolTitle, "Protokoll der Jahreshauptversammlung")
        XCTAssertEqual(MeetingKind.vorstandssitzung.leitungLabel, "Sitzungsleitung")
        XCTAssertEqual(MeetingKind.mitgliederversammlung.leitungLabel, "Versammlungsleitung")
    }

    func testVoteTallyCompleteness() {
        XCTAssertFalse(VoteTally.offen.isComplete)
        XCTAssertTrue(VoteTally.einstimmig().isComplete)
        XCTAssertTrue(VoteTally.counted(12, 3, 1).isComplete)
        XCTAssertFalse(VoteTally(mode: .gezaehlt, yes: 12, no: nil, abstain: 1).isComplete)
        XCTAssertEqual(VoteTally.counted(12, 3, 1).totalCast, 16)
        XCTAssertNil(VoteTally.einstimmig(abstain: 2).totalCast, "yes unknown when unanimous")
    }
}

final class FormatTests: XCTestCase {
    func testGermanDates() {
        let d = GermanFormat.day(2026, 3, 13, hour: 19)
        XCTAssertEqual(GermanFormat.longDate(d), "Freitag, 13. März 2026")
        XCTAssertEqual(GermanFormat.shortDate(d), "13.03.2026")
        XCTAssertEqual(GermanFormat.mediumDate(d), "13. März 2026")
    }

    func testLateEveningStaysOnTheSameDayInBerlin() {
        // 23:30 in Berlin is already the next day in UTC+3 but must stay the 13th here.
        let d = GermanFormat.day(2026, 3, 13, hour: 23, minute: 30)
        XCTAssertEqual(GermanFormat.shortDate(d), "13.03.2026")
    }

    func testElapsedAndDuration() {
        XCTAssertEqual(GermanFormat.elapsed(247), "4:07")
        XCTAssertEqual(GermanFormat.elapsed(4357), "1:12:37")
        XCTAssertEqual(GermanFormat.duration(7342), "2 Std. 2 Min.")
        XCTAssertEqual(GermanFormat.duration(2880), "48 Min.")
        XCTAssertEqual(GermanFormat.duration(3600), "1 Std.")
    }

    func testFileSafeNames() {
        XCTAssertEqual(GermanFormat.fileSafe("Außerordentliche Mitgliederversammlung"), "Ausserordentliche-Mitgliederversammlung")
        XCTAssertEqual(GermanFormat.fileSafe("Prüfung / Bücher (2026)"), "Pruefung-Buecher-2026")
    }
}

final class TemplateTests: XCTestCase {
    func testEveryKindHasANumberedAgendaStartingWithQuorumAndEndingWithVerschiedenes() {
        for kind in MeetingKind.allCases {
            let items = AgendaTemplate.items(for: kind)
            XCTAssertEqual(items.map(\.number), Array(1...items.count), kind.title)
            XCTAssertTrue(items.first?.title.contains("Beschlussfähigkeit") ?? false, kind.title)
            XCTAssertEqual(items.last?.title, "Verschiedenes", kind.title)
        }
        XCTAssertTrue(AgendaTemplate.titles(for: .jahreshauptversammlung).contains("Entlastung des Vorstands"))
    }
}
