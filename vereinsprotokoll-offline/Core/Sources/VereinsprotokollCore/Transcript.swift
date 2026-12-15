import Foundation

/// A recognised word with its time, as the speech recogniser delivers it. `text` includes trailing punctuation.
public struct TimedWord: Equatable, Sendable {
    public var start: Double
    public var duration: Double
    public var text: String

    public init(start: Double, duration: Double, text: String) {
        self.start = start
        self.duration = duration
        self.text = text
    }
}

public enum TranscriptBuilder {
    /// Groups words into sentence-like segments: a break after ., ! or ?, after a pause of `pause` seconds, or
    /// after `maxWords` words.
    public static func segments(from words: [TimedWord], pause: Double = 1.5, maxWords: Int = 40) -> [TranscriptSegment] {
        var result: [TranscriptSegment] = []
        var current: [TimedWord] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let text = current.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                .joined(separator: " ")
            result.append(TranscriptSegment(start: first.start, duration: max(0, last.start + last.duration - first.start),
                                            text: text))
            current = []
        }
        for w in words.sorted(by: { $0.start < $1.start }) {
            if let last = current.last, w.start - (last.start + last.duration) >= pause { flush() }
            current.append(w)
            let t = w.text.trimmingCharacters(in: .whitespaces)
            if let end = t.last, ".!?".contains(end) { flush() } else if current.count >= maxWords { flush() }
        }
        flush()
        return result
    }

    /// Shifts segments recognised from a chunk that starts `offset` seconds into the recording.
    public static func shifted(_ segments: [TranscriptSegment], by offset: Double) -> [TranscriptSegment] {
        segments.map { TranscriptSegment(start: $0.start + offset, duration: $0.duration, text: $0.text) }
    }
}

public enum TranscriptAssigner {
    /// Assigns each segment to the TOP that was current at the segment's midpoint. Speech before the first marker
    /// belongs to the first TOP of the agenda. Markers may be in any order and may name the same TOP twice
    /// (going back to an earlier TOP).
    public static func assign(_ segments: [TranscriptSegment], markers: [AgendaMarker],
                              agenda: [AgendaItem]) -> [UUID: [TranscriptSegment]] {
        var out: [UUID: [TranscriptSegment]] = [:]
        let known = Set(agenda.map(\.id))
        let sorted = markers.filter { known.contains($0.itemID) }.sorted { $0.seconds < $1.seconds }
        guard let fallback = sorted.first?.itemID ?? agenda.first?.id else { return [:] }
        for seg in segments.sorted(by: { $0.start < $1.start }) {
            let t = seg.midpoint
            var owner = agenda.first?.id ?? fallback
            for m in sorted where m.seconds <= t { owner = m.itemID }
            out[owner, default: []].append(seg)
        }
        return out
    }

    /// Joined text per TOP.
    public static func excerpts(_ segments: [TranscriptSegment], markers: [AgendaMarker],
                                agenda: [AgendaItem]) -> [UUID: String] {
        assign(segments, markers: markers, agenda: agenda).mapValues { $0.map(\.text).joined(separator: " ") }
    }

    /// Start and end (seconds) of each TOP in the recording, for "ab hier anhören".
    public static func spans(markers: [AgendaMarker], agenda: [AgendaItem], duration: Double?) -> [UUID: ClosedRange<Double>] {
        let known = Set(agenda.map(\.id))
        let sorted = markers.filter { known.contains($0.itemID) }.sorted { $0.seconds < $1.seconds }
        var out: [UUID: ClosedRange<Double>] = [:]
        for (i, m) in sorted.enumerated() {
            let end = i + 1 < sorted.count ? sorted[i + 1].seconds : (duration ?? m.seconds)
            // The first stretch of a TOP wins if it was visited twice.
            if out[m.itemID] == nil { out[m.itemID] = m.seconds...max(m.seconds, end) }
        }
        return out
    }
}

/// Splits a recording into pieces short enough for on-device recognition, cutting at TOP changes first.
public enum ChunkPlanner {
    public typealias Chunk = AudioSpan

    public static func plan(duration: Double, markers: [AgendaMarker], maxLength: Double = 55) -> [Chunk] {
        guard duration > 0, maxLength > 0 else { return [] }
        var cuts = Set<Double>([0, duration])
        for m in markers where m.seconds > 0.5 && m.seconds < duration - 0.5 { cuts.insert(m.seconds) }
        let points = cuts.sorted()
        var chunks: [Chunk] = []
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let pieces = max(1, Int(((b - a) / maxLength - 0.0001).rounded(.up)))
            let size = (b - a) / Double(pieces)
            for p in 0..<pieces {
                let s = a + Double(p) * size
                let e = p == pieces - 1 ? b : s + size
                if e - s > 0.05 { chunks.append(Chunk(start: s, end: e)) }
            }
        }
        return chunks
    }
}

/// Fills a meeting from its transcript: excerpts per TOP, vote proposals as drafts, and extractive summaries for TOPs
/// that have no text yet. Never touches confirmed resolutions or notes the user wrote.
public enum MeetingAnalysis {
    /// `failed` are the pieces the recogniser could not read; `chunkCount` how many pieces there were in total.
    public static func apply(transcript: [TranscriptSegment], to meeting: inout Meeting, summarize: Bool = true,
                             maxSummarySentences: Int = 3, failed: [AudioSpan] = [], chunkCount: Int? = nil) {
        meeting.transcript = transcript
        meeting.transcriptionState = .fertig
        meeting.untranscribedChunks = failed
        if let chunkCount { meeting.transcriptChunkCount = chunkCount }
        let markers = meeting.recording?.markers ?? []
        let excerpts = TranscriptAssigner.excerpts(transcript, markers: markers, agenda: meeting.agenda)
        for i in meeting.agenda.indices {
            let id = meeting.agenda[i].id
            let text = excerpts[id] ?? ""
            meeting.agenda[i].transcriptExcerpt = text
            // A vote already confirmed (same kind and count) is not proposed again after a new transcription.
            let confirmed = meeting.agenda[i].resolutions
            meeting.agenda[i].drafts = VoteExtractor.extract(from: text).map { $0.draft() }.filter { d in
                !confirmed.contains { $0.kind == d.kind && $0.votes == d.votes }
            }
            if summarize, meeting.agenda[i].notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !text.isEmpty {
                let summary = ExtractiveSummarizer.summarize(text, maxSentences: maxSummarySentences)
                if !summary.isEmpty {
                    meeting.agenda[i].notes = summary
                    meeting.agenda[i].summarySource = .auszug
                }
            }
        }
    }

    /// After retrying the pieces that failed: replaces what was in `retried` with the new segments, keeps the rest,
    /// and recomputes excerpts and drafts. `stillFailed` are the pieces that failed again.
    public static func applyRetry(newSegments: [TranscriptSegment], retried: [AudioSpan], stillFailed: [AudioSpan],
                                  to meeting: inout Meeting) {
        func inRetried(_ seg: TranscriptSegment) -> Bool {
            retried.contains { seg.midpoint >= $0.start && seg.midpoint < $0.end }
        }
        let kept = meeting.transcript.filter { !inRetried($0) }
        let merged = (kept + newSegments).sorted { $0.start < $1.start }
        apply(transcript: merged, to: &meeting, failed: stillFailed)
    }

    /// Moves a draft into the confirmed resolutions (after the user checked or edited it).
    public static func confirmDraft(_ draft: Resolution, itemID: UUID, in meeting: inout Meeting) {
        guard let i = meeting.agenda.firstIndex(where: { $0.id == itemID }) else { return }
        meeting.agenda[i].drafts.removeAll { $0.id == draft.id }
        if let j = meeting.agenda[i].resolutions.firstIndex(where: { $0.id == draft.id }) {
            meeting.agenda[i].resolutions[j] = draft
        } else {
            meeting.agenda[i].resolutions.append(draft)
        }
    }

    public static func discardDraft(_ draftID: UUID, itemID: UUID, in meeting: inout Meeting) {
        guard let i = meeting.agenda.firstIndex(where: { $0.id == itemID }) else { return }
        meeting.agenda[i].drafts.removeAll { $0.id == draftID }
    }
}
