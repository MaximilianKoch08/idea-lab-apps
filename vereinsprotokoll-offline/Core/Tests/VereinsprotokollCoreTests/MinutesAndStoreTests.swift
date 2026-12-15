import XCTest
@testable import VereinsprotokollCore

final class MinutesTests: XCTestCase {
    var meeting: Meeting {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        return m
    }

    func testHeaderAndFacts() {
        let doc = MinutesRenderer.render(meeting)
        XCTAssertEqual(doc.blocks[0], .title("Protokoll der Jahreshauptversammlung"))
        XCTAssertEqual(doc.blocks[1], .subtitle("Kleingartenverein Am Mühlbach e.V."))
        guard case .facts(let facts) = doc.blocks[2] else { return XCTFail("facts expected") }
        XCTAssertEqual(facts.map(\.label), ["Datum", "Ort", "Beginn", "Ende", "Versammlungsleitung", "Protokollführung"])
        XCTAssertEqual(facts[0].value, "Freitag, 13. März 2026")
        XCTAssertEqual(facts[2].value, "19:02 Uhr")
        XCTAssertEqual(facts[3].value, "21:05 Uhr")
        XCTAssertEqual(doc.fileName, "Protokoll-Jahreshauptversammlung-2026-03-13")
    }

    func testAttendanceInvitationAndQuorum() {
        let text = MinutesRenderer.render(meeting).plainText
        XCTAssertTrue(text.contains("Anwesend waren 23 von 41 stimmberechtigten Mitgliedern (siehe Anwesenheitsliste). Gäste: 1 (Herr Brandt, Bezirksverband Leipzig)."))
        XCTAssertTrue(text.contains("Zur Versammlung wurde am 14.02.2026 form- und fristgerecht eingeladen."))
        XCTAssertTrue(text.contains("Die Versammlung war mit 23 von 41 stimmberechtigten Mitgliedern beschlussfähig."))
    }

    func testAgendaAndResolutions() {
        let text = MinutesRenderer.render(meeting).plainText
        XCTAssertTrue(text.contains("TOP 6  Erhöhung der Wasserumlage"))
        XCTAssertTrue(text.contains("TOP 4: Entlastung des Vorstands"))
        XCTAssertTrue(text.contains("Abstimmung: 18 Ja, 1 Nein, 4 Enthaltungen – angenommen, Entlastung erteilt"))
        XCTAssertTrue(text.contains("Wahl: 20 Ja, 1 Nein, 2 Enthaltungen – gewählt"))
        XCTAssertTrue(text.contains("Sabine Wendt nahm die Wahl an."))
        XCTAssertTrue(text.contains("Antrag: Die Wasserumlage wird ab der Saison 2026 von 18 € auf 24 € je Parzelle und Jahr erhöht."))
        XCTAssertTrue(text.contains("Ende der Versammlung: 21:05 Uhr"))
    }

    func testSignatureLines() {
        let doc = MinutesRenderer.render(meeting)
        XCTAssertEqual(doc.blocks.last, .signatures([
            ProtocolSignature(role: "Versammlungsleitung", name: "Jürgen Albrecht (1. Vorsitzender)"),
            ProtocolSignature(role: "Protokollführung", name: "Monika Seidel (Schriftführerin)"),
        ]))
        XCTAssertTrue(doc.plainText.contains("Ort, Datum, Unterschrift – Protokollführung: Monika Seidel (Schriftführerin)"))
    }

    func testSatzungsaenderungShowsRequiredMajority() {
        var m = meeting
        m.agenda[5].resolutions = [Resolution(antragstext: "§ 7 Abs. 2 erhält folgende Fassung: …", kind: .satzungsaenderung,
                                              votes: .counted(16, 5, 2))]
        let r = MinutesRenderer.resolution(m.agenda[5].resolutions[0], in: m)
        XCTAssertEqual(r.extraLines.first, "Erforderliche Mehrheit: drei Viertel der abgegebenen Stimmen.")
        XCTAssertEqual(r.voteLine, "Abstimmung: 16 Ja, 5 Nein, 2 Enthaltungen – angenommen")
        XCTAssertFalse(r.isRejected)
    }

    func testEmptyMeetingRendersHonestly() {
        let m = Meeting(kind: .vorstandssitzung, date: GermanFormat.day(2026, 11, 24))
        let text = MinutesRenderer.render(m).plainText
        XCTAssertTrue(text.contains("PROTOKOLL DER VORSTANDSSITZUNG"))
        XCTAssertTrue(text.contains("Verein (Name fehlt)"))
        XCTAssertTrue(text.contains("Sitzungsleitung: —"))
        XCTAssertTrue(text.contains("Die Zahl der Anwesenden wurde nicht festgehalten."))
        XCTAssertTrue(text.contains("Keine Tagesordnung erfasst."))
        XCTAssertTrue(text.contains("Ende der Sitzung: _____ Uhr"))
    }

    func testInvitationNotProper() {
        var m = meeting
        m.einladung = Invitation(date: GermanFormat.day(2026, 3, 6), ordnungsgemaess: false)
        XCTAssertEqual(MinutesRenderer.invitationSentence(m), "Die Einladung vom 06.03.2026 war nicht form- und fristgerecht.")
    }

    func testQuorumRuleIsExplainedWhenSet() {
        var m = meeting
        m.rules.quorum = .prozent(50)
        let text = MinutesRenderer.render(m).plainText
        XCTAssertTrue(text.contains("Die Versammlung war mit 23 von 41 stimmberechtigten Mitgliedern beschlussfähig. Erforderlich waren mindestens 21 Anwesende"))
    }
}

final class CheckTests: XCTestCase {
    func ids(_ m: Meeting) -> [String] { Pruefung.hinweise(m).map(\.id) }

    func testFinishedSampleOnlyMissesTheEndTime() {
        let hints = Pruefung.hinweise(SampleData.meeting(stage: .fertig))
        XCTAssertEqual(hints.map(\.id), ["ende"])
        XCTAssertEqual(hints.first?.text, "Die Uhrzeit des Endes fehlt. Nach der Aufnahme etwa 21:05 Uhr.")
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        XCTAssertEqual(Pruefung.hinweise(m), [])
    }

    func testReviewStageListsDraftsAndAutomaticTexts() {
        let hints = Pruefung.hinweise(SampleData.meeting(stage: .pruefen))
        let draft = hints.first { $0.id.hasPrefix("vorschlag-") }
        XCTAssertEqual(draft?.schwere, .fehlt)
        XCTAssertEqual(draft?.itemID, SampleData.itemID(6))
        XCTAssertTrue(hints.contains { $0.id.hasPrefix("entwurf-") && $0.schwere == .pruefen })
    }

    func testMissingBasics() {
        let m = Meeting(date: Date())
        let found = Set(ids(m))
        for id in ["verein", "ort", "beginn", "ende", "leitung", "protokoll", "quorum", "einladung", "tagesordnung"] {
            XCTAssertTrue(found.contains(id), id)
        }
    }

    func testResolutionWithoutVotesOrMotion() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        let r = Resolution(antragstext: "", votes: .offen)
        m.agenda[6].resolutions = [r]
        let hints = Pruefung.hinweise(m)
        XCTAssertTrue(hints.contains { $0.id == "antrag-\(r.id)" })
        XCTAssertTrue(hints.contains { $0.id == "stimmen-\(r.id)" && $0.text.contains("Abstimmungsergebnis fehlt") })
        XCTAssertTrue(hints.allSatisfy { $0.resolutionID == nil || $0.resolutionID == r.id })
    }

    func testTooManyVotesAndContradictingResult() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        let r = Resolution(antragstext: "X", votes: .counted(15, 9, 3), result: .abgelehnt)
        m.agenda[6].resolutions = [r]
        let texts = Pruefung.hinweise(m).map(\.text)
        XCTAssertTrue(texts.contains { $0.contains("27 Stimmen eingetragen, aber nur 23") })
        XCTAssertTrue(texts.contains { $0.contains("Verkündet wurde „abgelehnt“") })
    }

    func testElectionWithoutAcceptance() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        m.agenda[4].resolutions[0].wahlAngenommen = nil
        XCTAssertTrue(Pruefung.hinweise(m).contains { $0.text.contains("Wahl annimmt") })
    }

    func testQuorumNotReached() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        m.rules.quorum = .mindestens(25)
        let hint = Pruefung.hinweise(m).first { $0.id == "quorum" }
        XCTAssertEqual(hint?.schwere, .pruefen)
        XCTAssertTrue(hint?.text.contains("23 anwesend, 25 nötig") ?? false)
    }

    func testInvitationProblems() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        m.einladung.ordnungsgemaess = false
        XCTAssertEqual(Pruefung.hinweise(m).first { $0.id == "einladung" }?.schwere, .pruefen)
        m.einladung = Invitation(date: nil, ordnungsgemaess: true)
        XCTAssertTrue(ids(m).contains("einladungsdatum"))
    }

    func testSatzungsaenderungInBoardMeeting() {
        var m = SampleData.data().meetings[1]
        XCTAssertEqual(m.kind, .vorstandssitzung)
        m.agenda[1].resolutions[0].kind = .satzungsaenderung
        XCTAssertTrue(Pruefung.hinweise(m).contains { $0.text.contains("beschließt in der Regel die Mitgliederversammlung") })
    }

    func testEndBeforeStart() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 18, minute: 0)
        XCTAssertTrue(ids(m).contains("zeiten"))
    }
}

final class StoreTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testMissingFileStartsEmpty() {
        let store = MeetingStore(fileURL: dir.appendingPathComponent("data.json"))
        let r = store.load()
        XCTAssertEqual(r.outcome, .empty)
        XCTAssertEqual(r.data.meetings, [])
    }

    func testSaveAndLoad() throws {
        let url = dir.appendingPathComponent("sub/data.json")
        let store = MeetingStore(fileURL: url)
        let data = SampleData.data()
        try store.save(data)
        let r = MeetingStore(fileURL: url).load()
        XCTAssertEqual(r.outcome, .loaded)
        XCTAssertEqual(r.data, data)
    }

    func testDamagedFileIsKeptAsBackupAndAppStartsEmpty() throws {
        let url = dir.appendingPathComponent("data.json")
        let backups = dir.appendingPathComponent("Documents")
        try Data("{ kaputt".utf8).write(to: url)
        let store = MeetingStore(fileURL: url, backupDirectory: backups)
        let now = GermanFormat.day(2026, 12, 15, hour: 14, minute: 22)
        let r = store.load(now: now)
        XCTAssertEqual(r.data.meetings, [])
        guard case .damaged(let backup) = r.outcome else { return XCTFail("expected damaged, got \(r.outcome)") }
        XCTAssertEqual(backup.lastPathComponent, "vereinsprotokoll-beschaedigt-20261215-142200.json")
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "{ kaputt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        // Saving works again and does not touch the backup.
        try store.save(AppData())
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "{ kaputt")
    }

    func testWrongJSONShapeCountsAsDamaged() throws {
        let url = dir.appendingPathComponent("data.json")
        try Data("[1,2,3]".utf8).write(to: url)
        let r = MeetingStore(fileURL: url).load()
        if case .damaged = r.outcome {} else { XCTFail("expected damaged") }
    }

    func testSortedMeetingsNewestFirst() {
        let d = SampleData.data()
        XCTAssertEqual(d.sortedMeetings.map(\.kind), [.mitgliederversammlung, .vorstandssitzung, .jahreshauptversammlung])
    }
}
