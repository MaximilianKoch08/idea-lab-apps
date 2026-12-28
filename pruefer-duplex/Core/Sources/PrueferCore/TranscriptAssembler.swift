import Foundation

/// Builds one word list with times out of what recognisers send.
public struct TranscriptAssembler: Sendable {
    private var fixed: [TimedWord] = []
    private var tentative: [TimedWord] = []
    public init() {}
    public var words: [TimedWord] { fixed + tentative }

    /// SpeechTranscriber style: phrases in order. A tentative phrase replaces the previous tentative one, a final one stays.
    public mutating func phrase(_ words: [TimedWord], isFinal: Bool) {
        if isFinal { fixed += words; tentative = [] } else { tentative = words }
    }

    /// SFSpeechRecognizer style: always the whole text so far, without usable times. After a pause the on-device
    /// recogniser sometimes starts again from nothing; then the old text is kept.
    public mutating func whole(_ texts: [String], at time: TimeInterval) {
        if tentative.count >= 3, texts.count <= tentative.count / 2, texts.first?.lowercased() != tentative.first?.text.lowercased() {
            fixed += tentative; tentative = []
        }
        tentative = texts.enumerated().map { i, t in
            // A word keeps the time at which it first appeared.
            tentative.indices.contains(i) ? TimedWord(t, start: tentative[i].start, end: tentative[i].end) : TimedWord(t, start: time, end: time)
        }
    }

    /// The recogniser starts again on purpose. Its next text is added, not a correction.
    public mutating func keep() { fixed += tentative; tentative = [] }

    /// Splits a run of text evenly over its time range. For phrases without word times.
    public static func spread(_ text: String, from start: TimeInterval, to end: TimeInterval) -> [TimedWord] {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init), step = max(0, end - start) / Double(max(1, parts.count))
        return parts.enumerated().map { TimedWord($1, start: start + Double($0) * step, end: start + Double($0 + 1) * step) }
    }
}
