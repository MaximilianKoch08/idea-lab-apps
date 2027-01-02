import Foundation

/// A school or university subject ("Mathe LK", "Analysis I").
public struct Subject: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Short code shown in lists ("MA", "DE"). Derived from the name when empty.
    public var short: String
    /// Index into the app's fixed subject palette.
    public var colorIndex: Int
    /// Extra words that identify this subject in imported calendars ("Mathematik", "MA-LK").
    public var aliases: [String]
    /// Share of Klausuren in the Halbjahr average, 0...1 (see `GradeWeighting`). nil = 1:1 (saved before grades
    /// existed, or never changed). Values above 1 are read as percent.
    public var writtenWeight: Double?

    public init(id: UUID = UUID(), name: String, short: String = "", colorIndex: Int = 0, aliases: [String] = [],
                writtenWeight: Double? = nil) {
        self.id = id
        self.name = name
        self.short = short.isEmpty ? Subject.makeShort(name) : short
        self.colorIndex = colorIndex
        self.aliases = aliases
        self.writtenWeight = writtenWeight
    }

    /// "Mathe LK" → "MA", "Deutsch" → "DE", "Analysis I" → "AN".
    public static func makeShort(_ name: String) -> String {
        let letters = name.filter { $0.isLetter }
        return String(letters.prefix(2)).uppercased()
    }
}

public enum DeadlineKind: String, Codable, CaseIterable, Sendable {
    case klausur, test, abgabe, referat, hausaufgabe, sonstiges

    public var label: String {
        switch self {
        case .klausur: return "Klausur"
        case .test: return "Test"
        case .abgabe: return "Abgabe"
        case .referat: return "Referat"
        case .hausaufgabe: return "Hausaufgabe"
        case .sonstiges: return "Termin"
        }
    }

    /// Guesses the kind from a calendar title ("Klausur Analysis", "Abgabe Blatt 5"). By whole words and their ends:
    /// "Softwaretesten" is no test, "Individuelle Betreuung" is not due.
    public static func guess(from text: String) -> DeadlineKind {
        let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        func ends(_ tails: [String]) -> Bool { words.contains { w in tails.contains { w.hasSuffix($0) } } }
        func has(_ whole: [String]) -> Bool { words.contains(where: whole.contains) }
        if ends(["klausur", "klausuren", "prüfung", "prüfungen", "klausurtermin", "prüfungstermin"]) || has(["exam", "exams", "midterm", "schulaufgabe", "klassenarbeit", "kursarbeit"]) { return .klausur }
        if words.contains(where: { ($0.hasSuffix("test") || $0.hasSuffix("tests")) && !["protest", "latest", "attest", "contest"].contains($0) }) || has(["lzk", "quiz", "testat"]) { return .test }
        if ends(["referat", "referate", "präsentation", "präsentationen", "vortrag", "vorträge"]) { return .referat }
        if ends(["abgabe", "abgaben", "abgabetermin", "abgabefrist", "blatt"]) || has(["fällig", "due", "assignment", "deadline"]) { return .abgabe }
        if ends(["hausaufgabe", "hausaufgaben"]) || has(["ha"]) { return .hausaufgabe }
        return .sonstiges
    }
}

public enum DeadlineSource: String, Codable, Sendable {
    case manual, calendar
}

/// Moodle and the timetable are two links; a file is opened once.
public enum CalendarFeed: String, Codable, Sendable {
    case first, second, file
}

public struct Deadline: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var subjectID: UUID?
    public var title: String
    public var kind: DeadlineKind
    public var due: Date
    /// True when only the day matters (no time of day).
    public var allDay: Bool
    public var done: Bool
    public var source: DeadlineSource
    /// The calendar event's UID, used to update instead of duplicate on re-import.
    public var externalID: String?
    public var addedAt: Date
    /// For imports: the course the calendar files the event under (Moodle's CATEGORIES, e.g. "Q1-M-LK-Alb").
    /// nil for manual entries and for imports saved before this existed (filled in on the next import).
    public var course: String?
    /// The alias that "Für künftige Importe merken" added to the subject when this deadline was assigned, so a
    /// change of mind can take it back. nil otherwise.
    public var learnedAlias: String?
    /// Set on deadlines that were assigned together with another one (its id) through a remembered course.
    public var assignedAlongWith: UUID?
    /// When an exam or an appointment is over, the same day. nil: only the moment counts. Since version 8.
    public var end: Date?
    /// Which calendar it came from. nil: the first link, or entered by hand.
    public var feed: CalendarFeed?

    public init(id: UUID = UUID(), subjectID: UUID?, title: String, kind: DeadlineKind, due: Date,
                allDay: Bool = false, done: Bool = false, source: DeadlineSource = .manual,
                externalID: String? = nil, addedAt: Date = Date(), course: String? = nil, end: Date? = nil, feed: CalendarFeed? = nil) {
        self.end = end
        self.feed = feed
        self.id = id
        self.subjectID = subjectID
        self.title = title
        self.kind = kind
        self.due = due
        self.allDay = allDay
        self.done = done
        self.source = source
        self.externalID = externalID
        self.addedAt = addedAt
        self.course = course
    }
}

/// Where a note's text came from.
public enum NoteSource: String, Codable, Sendable {
    case typed, photo, scan, pdf
    /// A notebook with handwritten pages (`Note.notebook`).
    case notebook
    /// Any other file, kept as it is (Word, PowerPoint, text): `Note.fileName`. `body` is the text read from it.
    case file
}

/// Something the student wrote down or pasted for a subject: lesson notes, a summary, a task sheet,
/// or text recognised from photos and PDFs.
public struct Note: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var subjectID: UUID
    public var title: String
    public var body: String
    public var addedAt: Date
    /// nil for notes saved before sources existed (typed).
    public var source: NoteSource?
    public var pageCount: Int?
    /// Page map: index of the first line (of `body` split by newline) of each page. nil when unknown.
    public var pageStarts: [Int]?
    /// Headings, bold, highlighter … of a typed note. nil: plain text.
    public var format: TextFormat?
    /// Last change to the words, the pages or the strokes. nil: never changed since `addedAt`.
    public var editedAt: Date?
    /// Name of the stored file of a `.file` note, with its ending.
    public var fileName: String?
    /// False: the student switched this file off for the assistant. nil: it may read it.
    public var readByAssistant: Bool?
    /// Pages to write on. `body` then holds what can be read on them (`syncNotebookText`).
    public var notebook: Notebook?
    /// It came from this Moodle course. Since version 9.
    public var moodleCourse: Int?
    /// And is this file there (`MoodleFile.id`).
    public var moodleFile: String?

    public init(id: UUID = UUID(), subjectID: UUID, title: String, body: String, addedAt: Date = Date(),
                source: NoteSource? = nil, pageCount: Int? = nil, pageStarts: [Int]? = nil, format: TextFormat? = nil) {
        self.id = id
        self.subjectID = subjectID
        self.title = title
        self.body = body
        self.addedAt = addedAt
        self.source = source
        self.pageCount = pageCount
        self.pageStarts = pageStarts
        self.format = format
    }

    public var isReadByAssistant: Bool { readByAssistant ?? true }

    /// What the lists sort by: a notebook used all year stays on top.
    public var lastTouched: Date { max(editedAt ?? addedAt, addedAt) }

    /// The 1-based page that line `line` of the body is on, or nil without a page map.
    public func page(forLine line: Int) -> Int? {
        guard let starts = pageStarts, !starts.isEmpty, line >= 0 else { return nil }
        return (starts.lastIndex { $0 <= line } ?? 0) + 1
    }

    /// After the student edited the body: the page map stays only while the lines still line up.
    public mutating func keepPageMapIfLinesUnchanged(from oldBody: String) {
        guard pageStarts != nil else { return }
        if body.components(separatedBy: "\n").count != oldBody.components(separatedBy: "\n").count {
            pageStarts = nil
        }
    }
}

public struct ChatMessage: Codable, Hashable, Identifiable, Sendable {
    public enum Role: String, Codable, Sendable { case student, tutor }
    public var id: UUID
    public var subjectID: UUID
    public var role: Role
    public var text: String
    /// Titles of the notes the answer was built from ("[1] Folien Analysis, S. 4" for model answers).
    public var sources: [String]
    public var at: Date
    /// Tutor answers: where the answer came from. nil for questions and for answers saved before this existed.
    /// Adding a case needs a new `AppData.schemaVersion` (an older build skips messages it can't read).
    public var origin: ReplyOrigin?
    /// Model answers: for each source, the line of the notes behind it. nil otherwise and in older files.
    public var quotes: [String]?
    /// Tutor answers: how much of the subject's files was read for it. nil in older files.
    public var read: ReadReport?
    /// Where each of `sources` leads: titles alone are not enough, two scans of one day have the same. nil in older files.
    public var refs: [SourceRef]?
    /// Which conversation it belongs to (`Chats.id(of:)`). nil in messages from before there was a history.
    public var chat: UUID?
    /// The strong model that wrote an answer (`ReplyOrigin.cloud`).
    public var model: String?
    /// Asked beside this open file. Since version 8.
    public var file: UUID?
    /// All files the strong model had before it for this answer, also those it does not name. One that is locked later must not go out again in it.
    public var seen: [UUID]?
    /// The note this answer was put into (`AnswerNote`).
    public var keptIn: UUID?

    public init(id: UUID = UUID(), subjectID: UUID, chat: UUID? = nil, file: UUID? = nil, role: Role, text: String, sources: [String] = [], at: Date = Date(),
                origin: ReplyOrigin? = nil, quotes: [String]? = nil, read: ReadReport? = nil, refs: [SourceRef]? = nil, model: String? = nil, seen: [UUID]? = nil) {
        self.seen = seen
        self.model = model
        self.file = file
        self.id = id
        self.subjectID = subjectID
        self.role = role
        self.text = text
        self.sources = sources
        self.at = at
        self.origin = origin
        self.quotes = quotes
        self.read = read
        self.refs = refs
        self.chat = chat
    }
}

/// A place in a file: which one, and which page (from 1).
public struct SourceRef: Codable, Hashable, Sendable {
    public var note: UUID
    public var page: Int?

    public init(note: UUID, page: Int? = nil) {
        self.note = note
        self.page = page
    }
}

/// What the assistant looked at for one answer. It never gets all files: a search over all of them picks a few
/// places, and only those are read.
public struct ReadReport: Codable, Hashable, Sendable {
    /// Files with a place that was read, and all files that were searched.
    public var files: Int
    public var allFiles: Int
    public var words: Int
    public var allWords: Int
    /// A second round with other search words was needed.
    public var lookedTwice: Bool

    public init(files: Int, allFiles: Int, words: Int, allWords: Int, lookedTwice: Bool = false) {
        self.files = files
        self.allFiles = allFiles
        self.words = words
        self.allWords = allWords
        self.lookedTwice = lookedTwice
    }

    static func words(_ s: String) -> Int { s.split(whereSeparator: \.isWhitespace).count }

    /// Under an answer. The model really gets only a few places of the files; without it, the search went through all.
    public func line(byModel: Bool) -> String? {
        guard files > 0, words > 0 else { return nil }
        guard byModel else { return allFiles == 1 ? "Durchsucht: 1 Datei" : "Durchsucht: alle \(allFiles) Dateien" }
        func n(_ i: Int) -> String {
            let digits = String(i)
            return i < 10_000 ? digits : digits.dropLast(3) + "." + digits.suffix(3)
        }
        let what = allFiles == 1 ? "1 Datei" : "\(files) von \(allFiles) Dateien"
        return "Gelesen: \(what), \(n(min(words, allWords))) von \(n(allWords)) Wörtern"
    }
}
