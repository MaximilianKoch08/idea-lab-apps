import XCTest
@testable import VereinsprotokollCore

/// Fixes from the first independent review: unanimous rejection, false positives, legal wording, recovery, gaps.
final class UnanimousRejectionTests: XCTestCase {
    let simple = MajorityRule.bgbBeschluss

    func testEinstimmigAbgelehntIsRejected() {
        XCTAssertEqual(VoteEvaluator.evaluate(.einstimmigAbgelehnt(), rule: simple, present: 23).decision, .abgelehnt)
        XCTAssertEqual(VoteEvaluator.evaluate(.einstimmigAbgelehnt(abstain: 3), rule: simple, present: 23).decision, .abgelehnt)
        XCTAssertTrue(VoteTally.einstimmigAbgelehnt().isComplete)
    }

    func testVoteLineForUnanimousRejection() {
        let m = SampleData.meeting(stage: .geplant)
        let r = Resolution(antragstext: "X", votes: .einstimmigAbgelehnt(abstain: 2))
        XCTAssertEqual(VoteText.line(r, in: m), "Abstimmung: einstimmig bei 2 Enthaltungen abgelehnt")
        XCTAssertEqual(VoteText.line(Resolution(antragstext: "X", votes: .einstimmigAbgelehnt()), in: m),
                       "Abstimmung: einstimmig abgelehnt")
    }

    func testNoVotesAgainstButRejectedNeverReadsEinstimmigAbgelehnt() {
        let m = SampleData.meeting(stage: .geplant)
        // Recorded as "einstimmig" but announced as rejected: contradictory, so no "einstimmig … abgelehnt".
        let r = Resolution(antragstext: "X", votes: .einstimmig(abstain: 1), result: .abgelehnt)
        let line = VoteText.line(r, in: m)
        XCTAssertFalse(line.contains("einstimmig"), line)
        XCTAssertEqual(line, "Abstimmung: ohne Gegenstimmen, 1 Enthaltung – abgelehnt")
        // Unanimous with zero yes votes is rejected and written without "einstimmig".
        var zero = VoteTally.einstimmig()
        zero.yes = 0
        let z = Resolution(antragstext: "X", votes: zero)
        XCTAssertEqual(VoteEvaluator.evaluate(z, in: m).decision, .abgelehnt)
        XCTAssertFalse(VoteText.line(z, in: m).contains("einstimmig"))
    }

    func testExtractorReadsEinstimmigAbgelehnt() {
        let all = VoteExtractor.extract(from: "Der Antrag von Herrn Lehmann wurde einstimmig abgelehnt.")
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.votes, .einstimmigAbgelehnt())
        XCTAssertEqual(all.first?.outcome, .abgelehnt)
        let draft = all[0].draft()
        XCTAssertEqual(VoteEvaluator.evaluate(draft, in: SampleData.meeting(stage: .geplant)).decision, .abgelehnt)
    }
}

final class ExtractorFalsePositiveTests: XCTestCase {
    func testActiveSentenceAboutSomethingElseIsNoVote() {
        XCTAssertEqual(VoteExtractor.extract(from: "Die Gemeinde hat unseren Förderantrag abgelehnt."), [])
        XCTAssertEqual(VoteExtractor.extract(from: "Wie letztes Jahr beschlossen, wird der Herbstputz im Oktober gemacht."), [])
        XCTAssertEqual(VoteExtractor.extract(from: "Der Vorstand wurde 2024 gewählt und ist bis 2027 im Amt."), [])
    }

    func testPassiveWithMotionAsSubjectStillCounts() {
        let p = VoteExtractor.extract(from: "Der Antrag ist damit angenommen.")
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p.first?.outcome, .angenommen)
        XCTAssertEqual(p.first?.votes, .offen)
        XCTAssertEqual(VoteExtractor.extract(from: "Der Vorschlag des Vorstands wurde abgelehnt.").first?.outcome, .abgelehnt)
    }

    func testOutcomeAfterQuestionsCounts() {
        let p = VoteExtractor.extract(from: "Wer ist dafür? Wer ist dagegen? Niemand. Damit ist das angenommen.")
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p.first?.votes.no, 0)
    }

    func testForeignRejectionInsideATopDoesNotDisturbTheRealVote() {
        let text = """
        Die Gemeinde hat unseren Förderantrag abgelehnt, deshalb zahlen wir den Zaun selbst. \
        Der Vorstand beantragt, 2.000 Euro aus der Rücklage zu nehmen. \
        Der Antrag ist mit 19 Ja-Stimmen, 2 Nein-Stimmen und 2 Enthaltungen angenommen.
        """
        let all = VoteExtractor.extract(from: text)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.votes, .counted(19, 2, 2))
        XCTAssertEqual(all.first?.antragHint, "Der Vorstand beantragt, 2.000 Euro aus der Rücklage zu nehmen.")
    }

    func testNewKindsAreRecognised() {
        XCTAssertEqual(VoteExtractor.extract(from: "Der Antrag auf Auflösung des Vereins ist mit 30 Ja-Stimmen und 2 Nein-Stimmen angenommen.").first?.kind, .aufloesung)
        XCTAssertEqual(VoteExtractor.extract(from: "Die Änderung des Vereinszwecks in der Satzung ist einstimmig angenommen.").first?.kind, .zweckaenderung)
    }
}

final class LegalWordingTests: XCTestCase {
    func testBoardQuorumDefaultsToNotSet() {
        XCTAssertEqual(AppSettings().vorstandQuorum, .nichtFestgelegt)
        let board = AppSettings().newMeeting(kind: .vorstandssitzung, date: Date())
        var m = board
        m.mitgliederGesamt = 5
        m.anwesend = 4
        let q = Quorum.evaluate(m)
        XCTAssertEqual(q.status, .unbekannt)
        XCTAssertTrue(q.detail.contains("Satzungsregel eintragen"))
        XCTAssertTrue(Pruefung.hinweise(m).contains { $0.id == "quorum" && $0.text.contains("Satzungsregel eintragen") })
    }

    func testImproperInvitationGivesNoPlainQuorumStatement() {
        var m = SampleData.meeting(stage: .fertig)
        m.einladung.ordnungsgemaess = false
        XCTAssertEqual(Quorum.evaluate(m).status, .fraglich)
        let text = MinutesRenderer.render(m).plainText
        XCTAssertFalse(text.contains("stimmberechtigten Mitgliedern beschlussfähig"), text)
        XCTAssertTrue(text.contains("ob wirksam beschlossen werden konnte, ist zu prüfen"))
        let hint = Pruefung.hinweise(m).first { $0.id == "einladung" }
        XCTAssertTrue(hint?.text.contains("können unwirksam sein") ?? false)
        XCTAssertFalse(Pruefung.hinweise(m).contains { $0.text.contains("in der Regel unwirksam") })
    }

    func testEmptyTopGetsNoInventedText() {
        var m = SampleData.meeting(stage: .geplant)
        m.agenda[6].notes = ""
        XCTAssertFalse(MinutesRenderer.render(m).plainText.contains("Ohne Aussprache"))
    }

    func testZweckaenderungNeedsAllMembers() {
        let m = SampleData.meeting(stage: .geplant) // 41 members, 23 present
        let r = Resolution(antragstext: "§ 2 erhält folgende Fassung: …", kind: .zweckaenderung, votes: .einstimmig())
        let e = VoteEvaluator.evaluate(r, in: m)
        XCTAssertEqual(e.decision, .unklar)
        XCTAssertTrue(e.reason.contains("18 nicht anwesende Mitglieder müssen schriftlich zustimmen"))
        XCTAssertEqual(VoteEvaluator.evaluate(Resolution(kind: .zweckaenderung, votes: .counted(22, 1, 0)), in: m).decision, .abgelehnt)
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(41, 0, 0), rule: .bgbZweckaenderung, present: 41, members: 41).decision, .angenommen)
        let block = MinutesRenderer.resolution(r, in: m)
        XCTAssertEqual(block.extraLines.first, "Erforderliche Mehrheit: Zustimmung aller Mitglieder, nicht erschienene schriftlich.")
    }

    func testAufloesungNeedsThreeQuarters() {
        let m = SampleData.meeting(stage: .geplant)
        XCTAssertEqual(m.rules.majority(for: .aufloesung), .bgbAufloesung)
        XCTAssertEqual(VoteEvaluator.evaluate(Resolution(kind: .aufloesung, votes: .counted(15, 5, 3)), in: m).decision, .angenommen)
        XCTAssertEqual(VoteEvaluator.evaluate(Resolution(kind: .aufloesung, votes: .counted(14, 5, 4)), in: m).decision, .abgelehnt)
    }

    func testEntlastungWhereEveryoneVotedIsFlagged() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        XCTAssertFalse(Pruefung.hinweise(m).contains { $0.id.hasPrefix("stimmverbot") }, "board abstained in the sample")
        m.agenda[3].resolutions[0].votes = .counted(21, 2, 0)
        XCTAssertTrue(Pruefung.hinweise(m).contains { $0.id.hasPrefix("stimmverbot") && $0.text.contains("§ 34 BGB") })
    }

    func testMinutesArePastTense() {
        var m = SampleData.meeting(stage: .fertig)
        m.ende = ClockTime(hour: 21, minute: 5)
        let text = MinutesRenderer.render(m).plainText
        XCTAssertTrue(text.contains("Die Versammlung war mit 23 von 41"))
        XCTAssertTrue(text.contains("nahm die Wahl an"))
        XCTAssertFalse(text.contains("Anwesend sind"))
        XCTAssertTrue(SummaryPrompt.instructions.contains("Präteritum"))
    }

    func testOldSettingsWithoutNewRulesGetBGBDefaults() throws {
        let json = #"{"meetings":[],"settings":{"mitglieder":{"quorum":{"kind":"keine","value":0}}}}"#
        let d = try AppData.decode(Data(json.utf8))
        XCTAssertEqual(d.settings.mitglieder.zweckaenderung, .bgbZweckaenderung)
        XCTAssertEqual(d.settings.mitglieder.aufloesung, .bgbAufloesung)
        XCTAssertEqual(d.settings.vorstandQuorum, .nichtFestgelegt)
    }
}

final class RecordingRobustnessTests: XCTestCase {
    func unfinished() -> Meeting {
        var m = SampleData.meeting(stage: .geplant)
        m.recording = RecordingInfo(fileName: "a.caf", startedAt: Date(), duration: nil,
                                    markers: [AgendaMarker(itemID: SampleData.itemID(1), seconds: 0),
                                              AgendaMarker(itemID: SampleData.itemID(2), seconds: 300),
                                              AgendaMarker(itemID: SampleData.itemID(3), seconds: 900)])
        return m
    }

    func testUnfinishedRecordingIsRecovered() {
        var m = unfinished()
        XCTAssertTrue(m.recording?.isUnfinished ?? false)
        XCTAssertTrue(RecordingRecovery.recover(&m, fileDuration: 620))
        XCTAssertEqual(m.recording?.duration, 620)
        XCTAssertEqual(m.recording?.recovered, true)
        XCTAssertEqual(m.recording?.markers.count, 2, "the marker after the readable end is dropped")
        XCTAssertTrue(Pruefung.hinweise(m).contains { $0.id == "wiederhergestellt" })
        XCTAssertFalse(RecordingRecovery.recover(&m, fileDuration: 620), "nothing to do twice")
    }

    func testMissingFileRemovesTheRecording() {
        var m = unfinished()
        RecordingRecovery.recover(&m, fileDuration: nil)
        XCTAssertNil(m.recording)
    }

    func testFinishedRecordingIsLeftAlone() {
        var m = SampleData.meeting(stage: .fertig)
        let before = m.recording
        XCTAssertFalse(RecordingRecovery.recover(&m, fileDuration: 10))
        XCTAssertEqual(m.recording, before)
    }

    func testGapsAreListed() {
        var m = SampleData.meeting(stage: .fertig)
        m.recording?.gaps = [RecordingGap(atSeconds: 2892, pausedSeconds: 130)]
        let hint = Pruefung.hinweise(m).first { $0.id == "luecke-0" }
        XCTAssertEqual(hint?.text, "Die Aufnahme war bei 48:12 für etwa 2 Min. unterbrochen. Was in dieser Zeit gesagt wurde, fehlt in der Abschrift.")
    }

    func testOldRecordingJSONDecodes() throws {
        let json = #"{"fileName":"x.m4a","startedAt":"2026-03-13T18:02:00Z","duration":7342,"markers":[]}"#
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let r = try dec.decode(RecordingInfo.self, from: Data(json.utf8))
        XCTAssertEqual(r.gaps, [])
        XCTAssertFalse(r.recovered)
        XCTAssertFalse(r.audioDeleted)
        XCTAssertFalse(r.isUnfinished)
    }

    func testFailedChunksAreReportedAndCanBeRetried() {
        var m = SampleData.meeting(stage: .geplant)
        m.recording = RecordingInfo(fileName: "x.caf", startedAt: Date(), duration: SampleData.recordingLength,
                                    markers: SampleData.markerSeconds.enumerated().map {
                                        AgendaMarker(itemID: SampleData.itemID($0.offset + 1), seconds: $0.element) })
        // TOP 6 (3637–6496 s) was not recognised in the first run.
        let hole = AudioSpan(start: 3637, end: 3692)
        let firstRun = SampleData.transcript.filter { !($0.midpoint >= hole.start && $0.midpoint < hole.end) }
        MeetingAnalysis.apply(transcript: firstRun, to: &m, failed: [hole], chunkCount: 140)
        XCTAssertEqual(m.transcriptionState, .fertig)
        let hint = Pruefung.hinweise(m).first { $0.id == "abschrift" }
        XCTAssertEqual(hint?.text, "1 von 140 Abschnitten der Aufnahme wurden nicht erkannt (ab 1:00:37). Erneut versuchen oder dort selbst nachtragen.")

        // Retry only the hole: its segments come back, the others stay, no duplicates.
        let retried = SampleData.transcript.filter { $0.midpoint >= hole.start && $0.midpoint < hole.end }
        XCTAssertFalse(retried.isEmpty)
        MeetingAnalysis.applyRetry(newSegments: retried, retried: [hole], stillFailed: [], to: &m)
        XCTAssertEqual(m.transcript, SampleData.transcript)
        XCTAssertEqual(m.untranscribedChunks, [])
        XCTAssertEqual(m.transcriptChunkCount, 140)
        XCTAssertFalse(Pruefung.hinweise(m).contains { $0.id == "abschrift" })
    }
}
