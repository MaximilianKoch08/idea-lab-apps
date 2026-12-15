import XCTest
@testable import VereinsprotokollCore

final class QuorumTests: XCTestCase {
    func testNoMinimumGivesTheStandardSentence() {
        let r = Quorum.evaluate(rule: .keine, members: 41, present: 23)
        XCTAssertEqual(r.status, .beschlussfaehig)
        XCTAssertEqual(r.sentence, "Die Versammlung war mit 23 von 41 stimmberechtigten Mitgliedern beschlussfähig.")
        XCTAssertNil(r.required)
    }

    func testFixedMinimum() {
        XCTAssertEqual(Quorum.evaluate(rule: .mindestens(20), members: 41, present: 23).status, .beschlussfaehig)
        XCTAssertEqual(Quorum.evaluate(rule: .mindestens(20), members: 41, present: 20).status, .beschlussfaehig)
        let r = Quorum.evaluate(rule: .mindestens(25), members: 41, present: 23)
        XCTAssertEqual(r.status, .nichtBeschlussfaehig)
        XCTAssertEqual(r.required, 25)
        XCTAssertEqual(r.sentence, "Die Versammlung war mit 23 von 41 stimmberechtigten Mitgliedern nicht beschlussfähig.")
        XCTAssertTrue(r.detail.contains("mindestens 25"))
    }

    func testFixedMinimumWorksWithoutTotal() {
        let r = Quorum.evaluate(rule: .mindestens(7), members: nil, present: 9)
        XCTAssertEqual(r.status, .beschlussfaehig)
        XCTAssertEqual(r.sentence, "Die Versammlung war mit 9 anwesenden Stimmberechtigten beschlussfähig.")
    }

    func testPercentRoundsUp() {
        // 25 % of 41 = 10,25 → 11 people.
        XCTAssertEqual(QuorumRule.prozent(25).required(members: 41), 11)
        XCTAssertEqual(QuorumRule.prozent(50).required(members: 40), 20)
        XCTAssertEqual(Quorum.evaluate(rule: .prozent(25), members: 41, present: 10).status, .nichtBeschlussfaehig)
        XCTAssertEqual(Quorum.evaluate(rule: .prozent(25), members: 41, present: 11).status, .beschlussfaehig)
    }

    func testMoreThanHalf() {
        XCTAssertEqual(QuorumRule.mehrAlsHaelfte.required(members: 41), 21)
        XCTAssertEqual(QuorumRule.mehrAlsHaelfte.required(members: 40), 21)
        XCTAssertEqual(QuorumRule.mehrAlsHaelfte.required(members: 5), 3)
    }

    func testPercentWithoutTotalIsUnknown() {
        let r = Quorum.evaluate(rule: .prozent(30), members: nil, present: 12)
        XCTAssertEqual(r.status, .unbekannt)
        XCTAssertTrue(r.detail.contains("Gesamtzahl"))
    }

    func testMissingAttendanceIsUnknown() {
        let r = Quorum.evaluate(rule: .keine, members: 41, present: nil)
        XCTAssertEqual(r.status, .unbekannt)
        XCTAssertEqual(r.sentence, "Die Beschlussfähigkeit wurde nicht festgestellt.")
    }

    func testMorePresentThanMembersIsFlagged() {
        let r = Quorum.evaluate(rule: .keine, members: 20, present: 23)
        XCTAssertEqual(r.status, .unbekannt)
        XCTAssertTrue(r.detail.contains("mehr Anwesende"))
    }

    func testBoardMeetingWording() {
        let r = Quorum.evaluate(rule: .mehrAlsHaelfte, members: 5, present: 4, kind: .vorstandssitzung)
        XCTAssertEqual(r.sentence, "Der Vorstand war mit 4 von 5 Vorstandsmitgliedern beschlussfähig.")
    }
}

final class VotingTests: XCTestCase {
    let simple = MajorityRule.bgbBeschluss
    let satzung = MajorityRule.bgbSatzungsaenderung

    func testSimpleMajorityIgnoresAbstentions() {
        // 10 yes, 9 no, 20 abstentions: passes under BGB § 32 (abstentions are not counted).
        let e = VoteEvaluator.evaluate(.counted(10, 9, 20), rule: simple, present: 41)
        XCTAssertEqual(e.decision, .angenommen)
        XCTAssertEqual(e.requirement, "erforderlich: mehr Ja- als Nein-Stimmen")
    }

    func testTieFails() {
        let e = VoteEvaluator.evaluate(.counted(9, 9, 1), rule: simple, present: 23)
        XCTAssertEqual(e.decision, .abgelehnt)
        XCTAssertTrue(e.reason.contains("Stimmengleichheit"))
    }

    func testAbstentionsCountAgainstWhenSatzungSaysPresentMembers() {
        let rule = MajorityRule(requirement: .einfach, basis: .anwesendeStimmberechtigte)
        // 11 of 23 present is not more than half.
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(11, 5, 7), rule: rule, present: 23).decision, .abgelehnt)
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(12, 5, 6), rule: rule, present: 23).decision, .angenommen)
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(12, 5, 6), rule: rule, present: nil).decision, .unklar)
    }

    func testThreeQuartersForSatzungsaenderung() {
        // 15 of 20 is exactly three quarters: enough.
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(15, 5, 3), rule: satzung, present: 23).decision, .angenommen)
        // 14 of 19 (73,7 %) is not.
        let e = VoteEvaluator.evaluate(.counted(14, 5, 4), rule: satzung, present: 23)
        XCTAssertEqual(e.decision, .abgelehnt)
        XCTAssertEqual(e.requirement, "erforderlich: drei Viertel der abgegebenen Stimmen (mindestens 15 von 19)")
    }

    func testTwoThirdsWhenTheSatzungSaysSo() {
        let rule = MajorityRule(requirement: .zweiDrittel, basis: .abgegebeneStimmen)
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(14, 7, 2), rule: rule, present: 23).decision, .angenommen)
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(13, 7, 3), rule: rule, present: 23).decision, .abgelehnt)
        XCTAssertEqual(VoteEvaluator.minimumYes(base: 21, requirement: .zweiDrittel), 14)
        XCTAssertEqual(VoteEvaluator.minimumYes(base: 20, requirement: .einfach), 11)
    }

    func testUnanimousPassesEvenWithAbstentions() {
        XCTAssertEqual(VoteEvaluator.evaluate(.einstimmig(abstain: 2), rule: simple, present: 23).decision, .angenommen)
        XCTAssertEqual(VoteEvaluator.evaluate(.einstimmig(), rule: satzung, present: 23).decision, .angenommen)
    }

    func testOnlyAbstentionsFails() {
        XCTAssertEqual(VoteEvaluator.evaluate(.counted(0, 0, 23), rule: simple, present: 23).decision, .abgelehnt)
    }

    func testMissingVotesAreUnclear() {
        XCTAssertEqual(VoteEvaluator.evaluate(.offen, rule: simple, present: 23).decision, .unklar)
        XCTAssertEqual(VoteEvaluator.evaluate(VoteTally(mode: .gezaehlt, yes: 12, no: nil), rule: simple, present: 23).decision, .unklar)
    }

    func testMoreVotesThanPresentIsFlagged() {
        let e = VoteEvaluator.evaluate(.counted(18, 5, 3), rule: simple, present: 23)
        XCTAssertEqual(e.decision, .angenommen)
        XCTAssertEqual(e.issues, ["Es sind 26 Stimmen eingetragen, aber nur 23 Stimmberechtigte anwesend."])
    }

    func testNegativeNumbersAreFlagged() {
        let e = VoteEvaluator.evaluate(.counted(5, -1, 0), rule: simple, present: 23)
        XCTAssertTrue(e.issues.contains("Negative Zahl bei Nein."))
    }

    func testVoteLines() {
        let m = SampleData.meeting(stage: .geplant)
        let r = Resolution(antragstext: "X", votes: .counted(18, 2, 1))
        XCTAssertEqual(VoteText.line(r, in: m), "Abstimmung: 18 Ja, 2 Nein, 1 Enthaltung – angenommen")
        let u = Resolution(antragstext: "X", votes: .einstimmig(abstain: 2))
        XCTAssertEqual(VoteText.line(u, in: m), "Abstimmung: einstimmig bei 2 Enthaltungen angenommen")
        let w = Resolution(kind: .wahl, kandidat: "Sabine Wendt", votes: .counted(20, 1, 2))
        XCTAssertEqual(VoteText.line(w, in: m), "Wahl: 20 Ja, 1 Nein, 2 Enthaltungen – gewählt")
        let o = Resolution(antragstext: "X")
        XCTAssertEqual(VoteText.line(o, in: m), "Abstimmung: Ergebnis nicht erfasst")
        let s = Resolution(antragstext: "X", kind: .satzungsaenderung, votes: .counted(14, 5, 4))
        XCTAssertEqual(VoteText.line(s, in: m), "Abstimmung: 14 Ja, 5 Nein, 4 Enthaltungen – abgelehnt")
    }

    func testAnnouncedResultWinsInTheLine() {
        let m = SampleData.meeting(stage: .geplant)
        let r = Resolution(antragstext: "X", votes: .counted(9, 9, 0), result: .angenommen)
        XCTAssertEqual(VoteText.line(r, in: m), "Abstimmung: 9 Ja, 9 Nein, 0 Enthaltungen – angenommen")
    }
}
