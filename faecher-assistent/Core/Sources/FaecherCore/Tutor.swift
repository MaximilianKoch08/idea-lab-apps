import Foundation

public struct TutorReply: Equatable, Sendable {
    public var text: String
    /// Citations ("Folien Analysis, S. 4"); for model answers numbered like the markers in the text ("[1] …").
    public var sources: [String]
    public var origin: ReplyOrigin

    public init(text: String, sources: [String], origin: ReplyOrigin = .notes) {
        self.text = text
        self.sources = sources
        self.origin = origin
    }
}

/// Where an answer came from, so the chat can label it.
public enum ReplyOrigin: String, Codable, Sendable {
    /// The notes search or the dates (no model).
    case notes
    /// Written by the on-device model from numbered passages of the notes, citations checked.
    case model
    /// The model was asked, but its answer failed the check (or it failed): this is the search instead.
    case notesAfterModel
}

/// Answers a question about one subject, using only that subject's notes and deadlines.
/// The real model plugs in here once Max has decided on the API key and budget.
public protocol SubjectTutor: Sendable {
    func reply(to question: String, subject: Subject, notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply
}

/// Offline stand-in: finds the passages in the student's own notes that share the most words with the question.
/// It never invents content, and says plainly when the notes don't cover the question.
public struct NotesSearchTutor: SubjectTutor {
    public init() {}

    static let stopwords: Set<String> = [
        "der", "die", "das", "und", "oder", "ein", "eine", "einen", "ist", "sind", "was", "wie", "wo", "wann", "warum",
        "ich", "du", "mir", "mich", "man", "zu", "im", "in", "am", "an", "auf", "mit", "von", "für", "den", "dem", "des",
        "nicht", "auch", "noch", "bei", "es", "sich", "wird", "werden", "kann", "erklär", "erkläre", "erklären", "bitte",
        "mal", "nochmal", "genau", "eigentlich", "heißt", "bedeutet", "gibt", "habe", "hab", "wir", "uns", "zum", "zur",
    ]

    static func terms(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.letters.union(.decimalDigits).inverted)
            .filter { $0.count >= 3 && !stopwords.contains($0) }
    }

    /// Crude German stemming so "Ableitungen" finds "Ableitung".
    static func stem(_ w: String) -> String {
        for suffix in ["ungen", "en", "er", "es", "e", "n", "s"] where w.count > suffix.count + 3 && w.hasSuffix(suffix) {
            return String(w.dropLast(suffix.count))
        }
        return w
    }

    struct Passage { var note: Note; var text: String; var line: Int }

    static func passages(_ notes: [Note]) -> [Passage] {
        notes.flatMap { n -> [Passage] in
            n.body.components(separatedBy: "\n").enumerated()
                .map { (offset: $0.offset, text: $0.element.trimmingCharacters(in: .whitespaces)) }
                .filter { $0.text.count > 12 }
                .map { Passage(note: n, text: $0.text, line: $0.offset) }
        }
    }

    /// "Folien Analysis, S. 4" when the note has several pages and a page map, else the title.
    static func citation(_ p: Passage) -> String {
        citation(note: p.note, line: p.line)
    }

    public func reply(to question: String, subject: Subject, notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply {
        let kind = DateQuestion.classify(question)
        if kind == .dates, let r = DateQuestion.answer(question, subject: subject, deadlines: deadlines, now: now) {
            return r
        }
        let found = notesReply(to: question, subject: subject, notes: notes)
        // "Wann begann …?" may be about the subject matter: the notes come first, the dates only when they have nothing.
        if kind == .maybeDates, found.sources.isEmpty,
           let r = DateQuestion.answer(question, subject: subject, deadlines: deadlines, now: now) {
            return r
        }
        return found
    }

    /// Question terms, stemmed: what the search (and the model's passage picker) looks for.
    static func queryTerms(_ question: String) -> Set<String> {
        Set(terms(question).map(stem))
    }

    /// 2 points per question term in the text, 1 per term in the note's title.
    static func score(_ qTerms: Set<String>, text: String, title: String) -> Int {
        let pTerms = Set(terms(text).map(stem))
        let titleTerms = Set(terms(title).map(stem))
        return qTerms.intersection(pTerms).count * 2 + qTerms.intersection(titleTerms).count
    }

    /// The search alone: the best three lines of the notes, or a plain "nothing there".
    func notesReply(to question: String, subject: Subject, notes: [Note], intro: String = "Aus deinen Notizen:") -> TutorReply {
        let qTerms = NotesSearchTutor.queryTerms(question)
        guard !qTerms.isEmpty else {
            return TutorReply(text: "Frag nach einem Begriff aus deinen Notizen, zum Beispiel „Was ist die Kettenregel?“.", sources: [])
        }
        let scored = NotesSearchTutor.passages(notes).enumerated().map { i, p -> (Passage, Int, Int) in
            (p, NotesSearchTutor.score(qTerms, text: p.text, title: p.note.title), i)
        }.filter { $0.1 >= 2 }.sorted { ($0.1, -$0.2) > ($1.1, -$1.2) }

        guard !scored.isEmpty else {
            if notes.isEmpty {
                return TutorReply(text: "Zu \(subject.name) hast du noch keine Notizen. Füg unter „Notizen“ deinen Hefteintrag oder ein Skript ein, dann suche ich darin.", sources: [])
            }
            return TutorReply(text: "Dazu steht nichts in deinen \(notes.count) Notizen zu \(subject.name).", sources: [])
        }
        let top = Array(scored.prefix(3))
        let lines = top.map { "• " + $0.0.text }
        var titles: [String] = []
        for t in top.map({ NotesSearchTutor.citation($0.0) }) where !titles.contains(t) { titles.append(t) }
        return TutorReply(text: intro + "\n" + lines.joined(separator: "\n"), sources: titles)
    }
}

/// Questions about dates ("Wann ist die nächste Klausur?") are answered from the subject's deadlines, never from
/// the notes or a model. Matched by whole words, so "Determinante" or "Wer gewann …" are not date questions.
public enum DateQuestion {
    public enum Kind: Equatable, Sendable {
        /// Clearly about a deadline: answered from the deadlines.
        case dates
        /// "Wann …" without a deadline word: could be subject matter ("Wann begann die Weimarer Republik?").
        case maybeDates
        case content
    }

    static let phrases = ["nächste klausur", "nächste abgabe", "nächster test", "nächste test", "schreiben wir"]
    static let deadlineWords: Set<String> = [
        "klausur", "klausuren", "test", "tests", "vokabeltest", "lzk", "abgabe", "abgaben", "abgeben", "referat",
        "präsentation", "vortrag", "hausaufgabe", "hausaufgaben", "prüfung", "prüfungen", "klassenarbeit",
        "kursarbeit", "facharbeit", "fällig", "deadline", "deadlines", "termin", "termine",
    ]

    public static func classify(_ question: String) -> Kind {
        let q = question.lowercased()
        let words = q.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        let namesDeadline = words.contains { w in
            deadlineWords.contains(w) || w.hasSuffix("klausur") || w.hasSuffix("termin") || w.hasSuffix("termine")
        }
        if phrases.contains(where: { q.contains($0) }) { return .dates }
        if words.contains(where: { ["termin", "termine", "deadline", "deadlines"].contains($0) || $0.hasSuffix("termin") }) {
            return .dates
        }
        guard words.contains("wann") else { return .content }
        return namesDeadline ? .dates : .maybeDates
    }

    /// The next open deadline (a Klausur or Test when the question names one), "kein Termin" for a "wann"
    /// question without one, nil when the question should go on to the notes.
    public static func answer(_ question: String, subject: Subject, deadlines: [Deadline], now: Date) -> TutorReply? {
        let q = question.lowercased()
        let schedule = Schedule()
        let open = deadlines.filter { !$0.done && !schedule.isOverdue($0, now: now) }.sorted { $0.due < $1.due }
        let wantsExam = q.contains("klausur") || q.contains("test")
        if let next = open.first(where: { !wantsExam || $0.kind == .klausur || $0.kind == .test }) ?? open.first {
            return TutorReply(text: "\(next.kind.label) „\(next.title)“: \(schedule.shortDate(next)), \(schedule.relativeLabel(for: next.due, now: now)).",
                              sources: [])
        }
        if q.contains("wann") {
            return TutorReply(text: "In \(subject.name) steht gerade kein Termin an.", sources: [])
        }
        return nil
    }
}

/// Free plan: a number of tutor questions per calendar day.
public struct DailyAllowance: Codable, Equatable, Sendable {
    public var limit: Int
    public var day: String
    public var used: Int

    public init(limit: Int = 15, day: String = "", used: Int = 0) {
        self.limit = limit
        self.day = day
        self.used = used
    }

    static func key(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    public func remaining(now: Date, calendar: Calendar = Schedule.germanCalendar()) -> Int {
        DailyAllowance.key(now, calendar: calendar) == day ? max(0, limit - used) : limit
    }

    /// Uses one question. Returns false (and changes nothing) when today's questions are used up.
    public mutating func consume(now: Date, calendar: Calendar = Schedule.germanCalendar()) -> Bool {
        let k = DailyAllowance.key(now, calendar: calendar)
        if k != day { day = k; used = 0 }
        guard used < limit else { return false }
        used += 1
        return true
    }
}
