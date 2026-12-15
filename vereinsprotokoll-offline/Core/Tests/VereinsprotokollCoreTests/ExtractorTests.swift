import XCTest
@testable import VereinsprotokollCore

final class NumberAndSentenceTests: XCTestCase {
    func testNumberWords() {
        XCTAssertEqual(GermanNumbers.value(of: "eins"), 1)
        XCTAssertEqual(GermanNumbers.value(of: "einer"), 1)
        XCTAssertEqual(GermanNumbers.value(of: "zwölf"), 12)
        XCTAssertEqual(GermanNumbers.value(of: "Siebzehn"), 17)
        XCTAssertEqual(GermanNumbers.value(of: "zwanzig"), 20)
        XCTAssertEqual(GermanNumbers.value(of: "dreiundzwanzig"), 23)
        XCTAssertEqual(GermanNumbers.value(of: "einunddreißig"), 31)
        XCTAssertEqual(GermanNumbers.value(of: "keine"), 0)
        XCTAssertEqual(GermanNumbers.value(of: "14"), 14)
        XCTAssertNil(GermanNumbers.value(of: "viele"))
    }

    func testEveryWordFromOneToTwenty() {
        let words = ["eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf",
                     "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn", "achtzehn", "neunzehn", "zwanzig"]
        for (i, w) in words.enumerated() { XCTAssertEqual(GermanNumbers.value(of: w), i + 1, w) }
    }

    func testSentenceSplitterKeepsAbbreviationsAndDates() {
        let s = SentenceSplitter.split("Der Kleingartenverein Am Mühlbach e. V. tagt heute. Die Kasse wurde am 10. Januar geprüft! Wer ist dagegen? Zwei.")
        XCTAssertEqual(s, ["Der Kleingartenverein Am Mühlbach e. V. tagt heute.", "Die Kasse wurde am 10. Januar geprüft!",
                           "Wer ist dagegen?", "Zwei."])
    }

    func testSentenceSplitterBreaksOnNewlinesAndKeepsTrailingText() {
        XCTAssertEqual(SentenceSplitter.split("Erster Satz\nzweiter Satz ohne Punkt"), ["Erster Satz", "zweiter Satz ohne Punkt"])
        XCTAssertEqual(SentenceSplitter.split("Ein Betrag von 1.635 Euro. Danach"), ["Ein Betrag von 1.635 Euro.", "Danach"])
    }
}

final class VoteExtractorTests: XCTestCase {
    func one(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> VoteProposal? {
        let all = VoteExtractor.extract(from: text)
        XCTAssertEqual(all.count, 1, "expected one proposal in: \(text)", file: file, line: line)
        return all.first
    }

    func testEinstimmigAngenommen() {
        let p = one("Der Antrag wurde einstimmig angenommen.")
        XCTAssertEqual(p?.votes, .einstimmig())
        XCTAssertEqual(p?.outcome, .angenommen)
    }

    func testEinstimmigBeiEnthaltungen() {
        let p = one("Der Antrag ist einstimmig bei zwei Enthaltungen angenommen.")
        XCTAssertEqual(p?.votes, .einstimmig(abstain: 2))
    }

    func testBeiZweiEnthaltungenAngenommenAsksToCheckVotesAgainst() {
        let p = one("Das ist bei zwei Enthaltungen angenommen.")
        XCTAssertEqual(p?.votes, .einstimmig(abstain: 2))
        XCTAssertEqual(p?.outcome, .angenommen)
        XCTAssertTrue(p?.notes.contains { $0.contains("Gegenstimmen wurden nicht genannt") } ?? false)
    }

    func testFullCountWithWords() {
        let p = one("Der Antrag ist mit zwölf Ja-Stimmen, drei Nein-Stimmen und einer Enthaltung angenommen.")
        XCTAssertEqual(p?.votes, .counted(12, 3, 1))
        XCTAssertEqual(p?.outcome, .angenommen)
        XCTAssertEqual(p?.notes, [])
    }

    func testFullCountWithDigits() {
        let p = one("Abgestimmt wurde mit 12 Ja-Stimmen, 3 Nein-Stimmen und 1 Enthaltung, damit beschlossen.")
        XCTAssertEqual(p?.votes, .counted(12, 3, 1))
    }

    func testDafuerDagegen() {
        let p = one("Das Ergebnis: 17 dafür, 2 dagegen, keine Enthaltungen. Der Antrag ist angenommen.")
        XCTAssertEqual(p?.votes, .counted(17, 2, 0))
        XCTAssertEqual(p?.outcome, .angenommen)
    }

    func testDafuerDagegenWithoutResultSentence() {
        let p = one("Siebzehn dafür, zwei dagegen, eine Enthaltung. Kommen wir zum nächsten Punkt.")
        XCTAssertEqual(p?.votes, .counted(17, 2, 1))
        XCTAssertNil(p?.outcome)
        XCTAssertTrue(p?.notes.contains("Das Ergebnis wurde nicht ausdrücklich verkündet.") ?? false)
    }

    func testRejected() {
        let p = one("Mit 8 Ja-Stimmen und 13 Gegenstimmen ist der Antrag abgelehnt.")
        XCTAssertEqual(p?.votes, .counted(8, 13, 0))
        XCTAssertEqual(p?.outcome, .abgelehnt)
    }

    func testNichtAngenommenIsRejected() {
        XCTAssertEqual(one("Der Antrag ist damit nicht angenommen, sechs dafür, neun dagegen.")?.outcome, .abgelehnt)
    }

    func testQuestionAndAnswerForm() {
        let p = one("Wer ist für den Antrag? Wer ist dagegen? Drei. Wer enthält sich? Eine. Damit ist der Antrag angenommen.")
        XCTAssertEqual(p?.votes.no, 3)
        XCTAssertEqual(p?.votes.abstain, 1)
        XCTAssertNil(p?.votes.yes)
        XCTAssertTrue(p?.notes.contains("Die Zahl der Ja-Stimmen wurde nicht genannt.") ?? false)
    }

    func testOhneGegenstimmen() {
        let p = one("Der Antrag wird mit 19 Stimmen ohne Gegenstimmen bei vier Enthaltungen angenommen.")
        XCTAssertEqual(p?.votes, .counted(19, 0, 4))
    }

    func testCompoundNumberWords() {
        let p = one("Einundzwanzig dafür, zwei dagegen, keine Enthaltung. Angenommen.")
        XCTAssertEqual(p?.votes, .counted(21, 2, 0))
    }

    func testMotionIsTakenFromTheStrongestSentenceBefore() {
        let text = """
        Der Vorstand beantragt, die Wasserumlage ab der Saison 2026 auf 24 Euro je Parzelle und Jahr zu erhöhen. \
        Frau Schubert fragt nach einer Abrechnung nach Verbrauch. Wir stimmen jetzt über den Antrag ab. \
        Der Antrag ist mit vierzehn Ja-Stimmen, sieben Nein-Stimmen und zwei Enthaltungen angenommen.
        """
        let p = one(text)
        XCTAssertEqual(p?.antragHint, "Der Vorstand beantragt, die Wasserumlage ab der Saison 2026 auf 24 Euro je Parzelle und Jahr zu erhöhen.")
        XCTAssertEqual(p?.kind, .einfach)
        XCTAssertEqual(p?.votes, .counted(14, 7, 2))
    }

    func testElectionWithCandidateAndAcceptance() {
        let text = """
        Vorgeschlagen ist Frau Sabine Wendt aus Parzelle 27. Weitere Vorschläge gibt es nicht. \
        Frau Wendt ist mit zwanzig Ja-Stimmen, einer Nein-Stimme und zwei Enthaltungen gewählt. \
        Frau Wendt, nehmen Sie die Wahl an? Ja, ich nehme die Wahl an.
        """
        let p = one(text)
        XCTAssertEqual(p?.kind, .wahl)
        XCTAssertEqual(p?.kandidat, "Sabine Wendt")
        XCTAssertEqual(p?.wahlAngenommen, true)
        XCTAssertEqual(p?.votes, .counted(20, 1, 2))
        XCTAssertEqual(p?.draft().kandidat, "Sabine Wendt")
    }

    func testElectionDeclined() {
        let p = one("Herr Krüger ist einstimmig gewählt. Herr Krüger nimmt die Wahl nicht an.")
        XCTAssertEqual(p?.wahlAngenommen, false)
        XCTAssertEqual(p?.kandidat, "Krüger")
    }

    func testEntlastungAndSatzungKinds() {
        XCTAssertEqual(one("Der Vorstand war mit achtzehn Ja-Stimmen, einer Nein-Stimme und vier Enthaltungen entlastet.")?.kind, .entlastung)
        let p = one("Der Vorstand beantragt eine Änderung der Satzung in Paragraf 7. Die Satzungsänderung ist mit 19 Ja, 2 Nein und 2 Enthaltungen angenommen.")
        XCTAssertEqual(p?.kind, .satzungsaenderung)
        XCTAssertEqual(p?.votes, .counted(19, 2, 2))
    }

    func testTwoVotesInOneTop() {
        let text = """
        Zuerst der Antrag von Herrn Lehmann auf 21 Euro. Der ist mit 6 Ja-Stimmen und 15 Nein-Stimmen abgelehnt. \
        Dann der Antrag des Vorstands auf 24 Euro. Der ist mit 14 Ja-Stimmen, 7 Nein-Stimmen und 2 Enthaltungen angenommen.
        """
        let all = VoteExtractor.extract(from: text)
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.first?.outcome, .abgelehnt)
        XCTAssertEqual(all.last?.votes, .counted(14, 7, 2))
        XCTAssertEqual(all.last?.antragHint, "Dann der Antrag des Vorstands auf 24 Euro.")
    }

    func testOrdinaryTalkGivesNoProposal() {
        let text = """
        Wir haben im Frühjahr die Hauptwasserleitung erneuert, das hat rund 4.300 Euro gekostet. \
        Elf Mitglieder haben ihre Stunden nicht geleistet. Gibt es Fragen zum Bericht? Das ist nicht der Fall.
        """
        XCTAssertEqual(VoteExtractor.extract(from: text), [])
    }

    func testDraftNeverCarriesOverWithoutConfirmation() {
        var m = SampleData.meeting(stage: .pruefen)
        let item = m.agenda[5]
        XCTAssertEqual(item.resolutions, [])
        XCTAssertEqual(item.drafts.count, 1)
        let draft = item.drafts[0]
        XCTAssertEqual(draft.votes, .counted(14, 7, 2))
        let doc = MinutesRenderer.render(m)
        XCTAssertFalse(doc.plainText.contains("14 Ja, 7 Nein"), "unconfirmed drafts must not be printed")
        MeetingAnalysis.confirmDraft(draft, itemID: item.id, in: &m)
        XCTAssertEqual(m.agenda[5].drafts, [])
        XCTAssertEqual(m.agenda[5].resolutions.count, 1)
        XCTAssertTrue(MinutesRenderer.render(m).plainText.contains("Abstimmung: 14 Ja, 7 Nein, 2 Enthaltungen – angenommen"))
    }
}
