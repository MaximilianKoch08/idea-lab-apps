import Foundation

public struct TutorReply: Equatable, Sendable {
    public var text: String
    public var sources: [String]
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
        let title = p.note.title.isEmpty ? "Ohne Titel" : p.note.title
        guard (p.note.pageCount ?? 0) > 1, let page = p.note.page(forLine: p.line) else { return title }
        return "\(title), S. \(page)"
    }

    public func reply(to question: String, subject: Subject, notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply {
        let q = question.lowercased()
        let schedule = Schedule()

        // Questions about dates are answered from the deadlines, not the notes.
        let asksForDate = ["wann", "termin", "deadline", "nächste klausur", "nächste abgabe", "nächster test", "nächste test"]
            .contains(where: { q.contains($0) })
        if asksForDate {
            let open = deadlines.filter { !$0.done && !schedule.isOverdue($0, now: now) }.sorted { $0.due < $1.due }
            let wantsExam = q.contains("klausur") || q.contains("test")
            if let next = open.first(where: { !wantsExam || $0.kind == .klausur || $0.kind == .test }) ?? open.first {
                return TutorReply(text: "\(next.kind.label) „\(next.title)“: \(schedule.shortDate(next)), \(schedule.relativeLabel(for: next.due, now: now)).",
                                  sources: [])
            }
            if q.contains("wann") {
                return TutorReply(text: "In \(subject.name) steht gerade kein Termin an.", sources: [])
            }
        }

        let qTerms = Set(NotesSearchTutor.terms(question).map(NotesSearchTutor.stem))
        guard !qTerms.isEmpty else {
            return TutorReply(text: "Frag nach einem Begriff aus deinen Notizen, zum Beispiel „Was ist die Kettenregel?“.", sources: [])
        }
        let scored = NotesSearchTutor.passages(notes).map { p -> (Passage, Int) in
            let pTerms = Set(NotesSearchTutor.terms(p.text).map(NotesSearchTutor.stem))
            let titleTerms = Set(NotesSearchTutor.terms(p.note.title).map(NotesSearchTutor.stem))
            return (p, qTerms.intersection(pTerms).count * 2 + qTerms.intersection(titleTerms).count)
        }.filter { $0.1 >= 2 }.sorted { $0.1 > $1.1 }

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
        return TutorReply(text: "Aus deinen Notizen:\n" + lines.joined(separator: "\n"), sources: titles)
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
