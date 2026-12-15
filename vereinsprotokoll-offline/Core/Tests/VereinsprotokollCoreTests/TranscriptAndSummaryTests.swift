import XCTest
@testable import VereinsprotokollCore

final class TranscriptTests: XCTestCase {
    let a = AgendaItem(number: 1, title: "Begrüßung")
    let b = AgendaItem(number: 2, title: "Kassenbericht")
    let c = AgendaItem(number: 3, title: "Verschiedenes")

    func testSegmentsGoToTheTopCurrentAtTheirMidpoint() {
        let markers = [AgendaMarker(itemID: a.id, seconds: 0), AgendaMarker(itemID: b.id, seconds: 100),
                       AgendaMarker(itemID: c.id, seconds: 200)]
        let segs = [TranscriptSegment(start: 10, duration: 5, text: "eins"),
                    TranscriptSegment(start: 96, duration: 2, text: "zwei"),
                    // Starts before the marker but mostly after it.
                    TranscriptSegment(start: 98, duration: 10, text: "drei"),
                    TranscriptSegment(start: 250, duration: 3, text: "vier")]
        let out = TranscriptAssigner.excerpts(segs, markers: markers, agenda: [a, b, c])
        XCTAssertEqual(out[a.id], "eins zwei")
        XCTAssertEqual(out[b.id], "drei")
        XCTAssertEqual(out[c.id], "vier")
    }

    func testSpeechBeforeTheFirstMarkerBelongsToTheFirstTop() {
        let markers = [AgendaMarker(itemID: b.id, seconds: 30)]
        let segs = [TranscriptSegment(start: 2, text: "Guten Abend"), TranscriptSegment(start: 40, text: "Die Kasse")]
        let out = TranscriptAssigner.excerpts(segs, markers: markers, agenda: [a, b, c])
        XCTAssertEqual(out[a.id], "Guten Abend")
        XCTAssertEqual(out[b.id], "Die Kasse")
    }

    func testGoingBackToAnEarlierTop() {
        let markers = [AgendaMarker(itemID: a.id, seconds: 0), AgendaMarker(itemID: b.id, seconds: 100),
                       AgendaMarker(itemID: a.id, seconds: 200)]
        let segs = [TranscriptSegment(start: 10, text: "x"), TranscriptSegment(start: 150, text: "y"),
                    TranscriptSegment(start: 210, text: "z")]
        let out = TranscriptAssigner.excerpts(segs, markers: markers, agenda: [a, b, c])
        XCTAssertEqual(out[a.id], "x z")
        XCTAssertEqual(out[b.id], "y")
        let spans = TranscriptAssigner.spans(markers: markers, agenda: [a, b, c], duration: 300)
        XCTAssertEqual(spans[a.id], 0...100)
        XCTAssertEqual(spans[b.id], 100...200)
    }

    func testMarkersOfDeletedTopsAreIgnored() {
        let gone = UUID()
        let markers = [AgendaMarker(itemID: a.id, seconds: 0), AgendaMarker(itemID: gone, seconds: 50)]
        let out = TranscriptAssigner.excerpts([TranscriptSegment(start: 60, text: "x")], markers: markers, agenda: [a, b])
        XCTAssertEqual(out[a.id], "x")
    }

    func testWordsBecomeSentenceSegments() {
        let words = [TimedWord(start: 0, duration: 0.4, text: "Guten"), TimedWord(start: 0.5, duration: 0.5, text: "Abend."),
                     TimedWord(start: 1.2, duration: 0.3, text: "Ich"), TimedWord(start: 1.6, duration: 0.6, text: "eröffne"),
                     // Long pause: new segment even without a period.
                     TimedWord(start: 5.0, duration: 0.5, text: "Zur"), TimedWord(start: 5.6, duration: 0.5, text: "Kasse")]
        let segs = TranscriptBuilder.segments(from: words)
        XCTAssertEqual(segs.map(\.text), ["Guten Abend.", "Ich eröffne", "Zur Kasse"])
        XCTAssertEqual(segs[1].start, 1.2)
        XCTAssertEqual(segs[1].duration, 1.0, accuracy: 0.0001)
        XCTAssertEqual(TranscriptBuilder.shifted(segs, by: 60)[2].start, 65.0)
    }

    func testChunksCutAtTopChangesAndStayShort() {
        let markers = [AgendaMarker(itemID: a.id, seconds: 0), AgendaMarker(itemID: b.id, seconds: 70)]
        let chunks = ChunkPlanner.plan(duration: 130, markers: markers, maxLength: 55)
        XCTAssertTrue(chunks.allSatisfy { $0.length <= 55.0001 })
        XCTAssertTrue(chunks.contains { abs($0.end - 70) < 0.001 }, "a chunk ends at the TOP change")
        XCTAssertEqual(chunks.first?.start, 0)
        XCTAssertEqual(chunks.last?.end, 130)
        // Contiguous, no gaps.
        for (x, y) in zip(chunks, chunks.dropFirst()) { XCTAssertEqual(x.end, y.start, accuracy: 0.0001) }
        XCTAssertEqual(ChunkPlanner.plan(duration: 0, markers: []), [])
        XCTAssertEqual(ChunkPlanner.plan(duration: 55, markers: []).count, 1)
    }

    func testSampleMeetingAnalysisFillsEveryTop() {
        let m = SampleData.meeting(stage: .pruefen)
        XCTAssertEqual(m.transcriptionState, .fertig)
        for item in m.agenda { XCTAssertFalse(item.transcriptExcerpt.isEmpty, item.title) }
        XCTAssertTrue(m.agenda[0].transcriptExcerpt.hasPrefix("So, äh, guten Abend"))
        XCTAssertTrue(m.agenda[5].transcriptExcerpt.contains("Wasserumlage"))
        // Entlastung and election were recognised.
        XCTAssertEqual(m.agenda[3].resolutions.first?.kind, .entlastung)
        XCTAssertEqual(m.agenda[3].resolutions.first?.votes, .counted(18, 1, 4))
        XCTAssertEqual(m.agenda[4].resolutions.first?.kind, .wahl)
        XCTAssertEqual(m.agenda[4].resolutions.first?.wahlAngenommen, true)
        // No vote in the reports.
        XCTAssertEqual(m.agenda[1].drafts + m.agenda[1].resolutions, [])
        XCTAssertEqual(m.agenda[2].drafts + m.agenda[2].resolutions, [])
    }

    func testAnalysisKeepsNotesTheUserWrote() {
        var m = SampleData.meeting(stage: .geplant)
        m.agenda[1].notes = "Mein eigener Text."
        m.agenda[1].summarySource = .manuell
        m.recording = RecordingInfo(fileName: "x.m4a", startedAt: Date(), duration: 7342,
                                    markers: SampleData.markerSeconds.enumerated().map {
                                        AgendaMarker(itemID: SampleData.itemID($0.offset + 1), seconds: $0.element) })
        MeetingAnalysis.apply(transcript: SampleData.transcript, to: &m)
        XCTAssertEqual(m.agenda[1].notes, "Mein eigener Text.")
        XCTAssertEqual(m.agenda[1].summarySource, .manuell)
        XCTAssertEqual(m.agenda[2].summarySource, .auszug)
    }

    func testNewTranscriptionDoesNotProposeConfirmedVotesAgain() {
        var m = SampleData.meeting(stage: .fertig)
        MeetingAnalysis.apply(transcript: SampleData.transcript, to: &m)
        XCTAssertTrue(m.agenda.allSatisfy { $0.drafts.isEmpty })
        XCTAssertEqual(m.agenda[5].resolutions.count, 1)
        XCTAssertEqual(m.agenda[5].summarySource, .manuell, "written texts stay")
    }

    func testDiscardDraft() {
        var m = SampleData.meeting(stage: .pruefen)
        let id = m.agenda[5].id
        let draftID = m.agenda[5].drafts[0].id
        MeetingAnalysis.discardDraft(draftID, itemID: id, in: &m)
        XCTAssertEqual(m.agenda[5].drafts, [])
        XCTAssertEqual(m.agenda[5].resolutions, [])
    }
}

final class SummaryTests: XCTestCase {
    func testFillerIsRemoved() {
        XCTAssertEqual(Filler.strip("Also, äh, genau, der Kassenbestand beträgt 8.912 Euro."), "Der Kassenbestand beträgt 8.912 Euro.")
        XCTAssertEqual(Filler.strip("Wir haben, ähm, sozusagen ein Minus."), "Wir haben ein Minus.")
        XCTAssertEqual(Filler.strip("So wurde es beschlossen."), "So wurde es beschlossen.", "'So' without comma is content")
        XCTAssertEqual(Filler.strip("Ja."), "Ja.", "a bare answer stays")
    }

    func testSummaryPicksSubstanceAndKeepsOrder() {
        let text = SampleData.spoken[2].joined(separator: " ")
        let s = ExtractiveSummarizer.summarize(text, maxSentences: 2)
        let sentences = SentenceSplitter.split(s)
        XCTAssertEqual(sentences.count, 2)
        XCTAssertTrue(s.contains("21.480 Euro"), s)
        XCTAssertFalse(s.lowercased().contains("äh"))
        XCTAssertFalse(s.hasPrefix("Ja, also"))
        // Original order.
        let positions = sentences.compactMap { sent in text.range(of: String(sent.prefix(20)))?.lowerBound }
        XCTAssertEqual(positions, positions.sorted())
    }

    func testSummaryRespectsMaximum() {
        let text = SampleData.spoken[1].joined(separator: " ")
        XCTAssertEqual(SentenceSplitter.split(ExtractiveSummarizer.summarize(text, maxSentences: 3)).count, 3)
        XCTAssertEqual(ExtractiveSummarizer.summarize(text, maxSentences: 0), "")
        XCTAssertEqual(ExtractiveSummarizer.summarize("", maxSentences: 3), "")
    }

    func testSummaryDropsQuestionsAndProceduralLines() {
        let text = "Gibt es Fragen zum Bericht? Die Stadt erhöht die Pacht ab 2027 um sechs Prozent für alle Parzellen. Vielen Dank für die Aufmerksamkeit heute Abend."
        XCTAssertEqual(ExtractiveSummarizer.summarize(text, maxSentences: 1),
                       "Die Stadt erhöht die Pacht ab 2027 um sechs Prozent für alle Parzellen.")
    }

    func testShortTextStillGivesSomething() {
        XCTAssertEqual(ExtractiveSummarizer.summarize("Keine Wortmeldungen.", maxSentences: 2), "Keine Wortmeldungen.")
    }

    func testPromptStaysWithinLimits() {
        let long = Array(repeating: SampleData.spoken[5].joined(separator: " "), count: 40).joined(separator: " ")
        let p = SummaryPrompt.prompt(title: "Erhöhung der Wasserumlage", transcript: long)
        XCTAssertTrue(p.hasPrefix("Tagesordnungspunkt: Erhöhung der Wasserumlage"))
        XCTAssertLessThan(p.count, SummaryPrompt.maxTranscriptCharacters + 200)
        XCTAssertTrue(SummaryPrompt.instructions.contains("Erfinde nichts"))
    }
}
