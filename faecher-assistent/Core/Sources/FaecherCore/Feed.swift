import Foundation

/// The "Was ist neu" list on the overview: what changed since the student last looked, and what is coming up.
public struct FeedItem: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case overdue, dueSoon, imported, noteAdded, cancelled }
    public var id: String
    public var kind: Kind
    public var subjectID: UUID?
    public var title: String
    public var detail: String
    public var date: Date
    /// What the row stands for: tapping it opens this deadline or note.
    public var deadlineID: UUID? = nil
    public var noteID: UUID? = nil
    /// A cancelled lesson: the day it would have been.
    public var lessonDay: Date? = nil
}

/// A deleted file, still there for a while.
public struct TrashedNote: Codable, Equatable, Identifiable, Sendable {
    public static let days = 30.0
    public var note: Note
    public var at: Date
    public var id: UUID { note.id }

    public init(note: Note, at: Date) {
        self.note = note
        self.at = at
    }
}

public struct AppData: Codable, Equatable, Sendable {
    public var subjects: [Subject]
    public var deadlines: [Deadline]
    public var notes: [Note]
    public var messages: [ChatMessage]
    public var calendarURL: String?
    public var lastImport: Date?
    public var lastSeenFeed: Date?
    public var allowance: DailyAllowance
    /// Oberstufe points. Missing in files saved before grades existed.
    public var grades: [Grade]
    /// "Apple Intelligence nutzen": on by default (Max, 21 Dec: Apple's free on-device model first). It only answers
    /// where the device can run it (`AnswerMode`); the student can switch it off. Missing in older files: on.
    public var answersWithAppleModel: Bool
    /// The student's Land, for the names of the Halbjahre. nil = not chosen: generic names (E1 … Q2.2).
    public var bundesland: Bundesland?
    /// "Zuletzt gelöscht": files stay here for 30 days and can be brought back.
    public var trash: [TrashedNote] = []
    /// The timetable entered by hand, every week anew.
    public var lessons: [Lesson] = []
    /// The timetable from a calendar (WebUntis, university): each lesson with its date. Replaced with every import.
    public var calendarLessons: [CalendarLesson] = []
    /// Which subject the name of a lesson in the calendar means, where the student had to say it.
    public var lessonNames: [String: UUID] = [:]
    /// The second calendar link (`CalendarFeed.second`).
    public var secondCalendarURL: String?
    /// When the second link was last loaded. `lastImport` is the first one's.
    public var secondImport: Date?
    /// The student's Moodle, once connected.
    public var moodle: MoodleLink?

    /// Version of the file format, written into every save. Files from before it existed count as 1. Raise it
    /// whenever an older build would lose the student's data on save (a new enum case, a field holding data it
    /// would drop): an older build then opens the file read-only instead of saving over it (`open`). Not raised for
    /// `bundesland` (run 8): an older build only drops the choice, so the Halbjahre show generic names again and
    /// every grade keeps its slot; a read-only app would be worse.
    /// 3: `ReplyOrigin.notesAfterModelError` (26 Dec); an older build would drop those answers.
    /// 9: Moodle: courses, and which files came from there (1 Jan).
    /// 8: the timetable, ends of exams, the file a question was asked beside (1 Jan).
    /// 7: answers of a strong model (`ReplyOrigin.cloud`), other readings of handwriting (`NotebookPage.guesses`) (31 Dec).
    /// 6: several conversations per subject (`ChatMessage.chat`) and a chat over all subjects (31 Dec).
    /// 5: pictures on pages, "Zuletzt gelöscht", other files (`NoteSource.file`), what the assistant may read (30 Dec).
    /// 4: notebooks and text formatting (`Note.notebook`, `Note.format`, `NoteSource.notebook`, 29 Dec); an older
    /// build would drop the pages and the formatting.
    public static let schemaVersion = 9

    public init(subjects: [Subject] = [], deadlines: [Deadline] = [], notes: [Note] = [], messages: [ChatMessage] = [],
                calendarURL: String? = nil, lastImport: Date? = nil, lastSeenFeed: Date? = nil,
                allowance: DailyAllowance = DailyAllowance(), grades: [Grade] = [], answersWithAppleModel: Bool = true,
                bundesland: Bundesland? = nil) {
        self.subjects = subjects
        self.deadlines = deadlines
        self.notes = notes
        self.messages = messages
        self.calendarURL = calendarURL
        self.lastImport = lastImport
        self.lastSeenFeed = lastSeenFeed
        self.allowance = allowance
        self.grades = grades
        self.answersWithAppleModel = answersWithAppleModel
        self.bundesland = bundesland
    }

    /// Names of the Halbjahre for the chosen Land (generic when none is chosen).
    public var halbjahrScheme: HalbjahrScheme { bundesland?.scheme ?? .generic }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, subjects, deadlines, notes, messages, calendarURL, lastImport, lastSeenFeed, allowance, grades
        case answersWithAppleModel, bundesland, trash, lessons, calendarLessons, lessonNames, secondCalendarURL, secondImport, moodle
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(AppData.schemaVersion, forKey: .schemaVersion)
        try c.encode(subjects, forKey: .subjects)
        try c.encode(deadlines, forKey: .deadlines)
        try c.encode(notes, forKey: .notes)
        try c.encode(messages, forKey: .messages)
        if !trash.isEmpty { try c.encode(trash, forKey: .trash) }
        if !lessons.isEmpty { try c.encode(lessons, forKey: .lessons) }
        if !calendarLessons.isEmpty { try c.encode(calendarLessons, forKey: .calendarLessons) }
        if !lessonNames.isEmpty { try c.encode(lessonNames, forKey: .lessonNames) }
        try c.encodeIfPresent(secondCalendarURL, forKey: .secondCalendarURL)
        try c.encodeIfPresent(secondImport, forKey: .secondImport)
        try c.encodeIfPresent(moodle, forKey: .moodle)
        try c.encodeIfPresent(calendarURL, forKey: .calendarURL)
        try c.encodeIfPresent(lastImport, forKey: .lastImport)
        try c.encodeIfPresent(lastSeenFeed, forKey: .lastSeenFeed)
        try c.encode(allowance, forKey: .allowance)
        try c.encode(grades, forKey: .grades)
        try c.encode(answersWithAppleModel, forKey: .answersWithAppleModel)
        try c.encodeIfPresent(bundesland, forKey: .bundesland)
    }

    /// Tolerant where it is safe: one damaged deadline, note, message or grade is skipped instead of costing the
    /// whole file, and lists or settings that are missing (older files) start empty. Only a file that is not an
    /// app-data object at all, or whose subjects cannot be read, fails; the store then keeps a copy (see `decode`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subjects = try c.decode([Subject].self, forKey: .subjects)
        func lossy<T: Decodable>(_ key: CodingKeys) throws -> [T] {
            try c.decodeIfPresent([Lossy<T>].self, forKey: key)?.compactMap(\.value) ?? []
        }
        deadlines = try lossy(.deadlines)
        notes = try lossy(.notes)
        messages = try lossy(.messages)
        trash = try lossy(.trash)
        lessons = try lossy(.lessons)
        calendarLessons = try lossy(.calendarLessons)
        lessonNames = (try? c.decodeIfPresent([String: UUID].self, forKey: .lessonNames)) ?? [:]
        secondCalendarURL = try? c.decodeIfPresent(String.self, forKey: .secondCalendarURL)
        // Until version 6 only one reading of the handwriting was kept: read it once more, now with what it could also say.
        if ((try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1) < 7 {
            for i in notes.indices {
                for k in notes[i].notebook?.pages.indices ?? 0..<0 where notes[i].notebook!.pages[k].pdfPage == nil || !notes[i].notebook!.pages[k].pdfText.isEmpty {
                    notes[i].notebook!.pages[k].needsReading = true
                }
            }
        }
        grades = try lossy(.grades)
        calendarURL = try? c.decodeIfPresent(String.self, forKey: .calendarURL)
        lastImport = try? c.decodeIfPresent(Date.self, forKey: .lastImport)
        secondImport = try? c.decodeIfPresent(Date.self, forKey: .secondImport)
        moodle = try? c.decodeIfPresent(MoodleLink.self, forKey: .moodle)
        // Until version 7 there was one link. A timetable belongs into the second, where its lessons count.
        if let link = calendarURL?.lowercased(), secondCalendarURL == nil, ((try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1) < 8,
           ["webuntis", "untis.at", "campus.tum", "tumonline", "campusonline"].contains(where: link.contains) {
            (secondCalendarURL, calendarURL) = (calendarURL, nil)
            for i in deadlines.indices where deadlines[i].source == .calendar { deadlines[i].feed = .second }
        }
        lastSeenFeed = try? c.decodeIfPresent(Date.self, forKey: .lastSeenFeed)
        allowance = (try? c.decodeIfPresent(DailyAllowance.self, forKey: .allowance)) ?? DailyAllowance()
        answersWithAppleModel = (try? c.decodeIfPresent(Bool.self, forKey: .answersWithAppleModel)) ?? true
        // Missing (older files) or unknown (a newer build's code): not chosen.
        bundesland = try? c.decodeIfPresent(Bundesland.self, forKey: .bundesland)
    }

    public func subject(_ id: UUID?) -> Subject? {
        guard let id else { return nil }
        return subjects.first { $0.id == id }
    }

    /// Removes a subject and everything that belongs only to it. Its deadlines and lessons stay, without a subject.
    public mutating func removeSubject(_ id: UUID) {
        let name = subject(id)?.name ?? ""
        for i in lessons.indices where lessons[i].subjectID == id {
            lessons[i].subjectID = nil
            lessons[i].title = [name, lessons[i].title].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        for i in calendarLessons.indices where calendarLessons[i].subjectID == id { calendarLessons[i].subjectID = nil }
        lessonNames = lessonNames.filter { $0.value != id }
        subjects.removeAll { $0.id == id }
        notes.removeAll { $0.subjectID == id }
        trash.removeAll { $0.note.subjectID == id }
        messages.removeAll { $0.subjectID == id }
        grades.removeAll { $0.subjectID == id }
        for i in deadlines.indices where deadlines[i].subjectID == id { deadlines[i].subjectID = nil }
        forgetMoodleFiles(of: id)
    }

    /// The subject is gone with its files: its courses are no longer loaded, and if they are chosen again the files come back.
    private mutating func forgetMoodleFiles(of subject: UUID) {
        guard var link = moodle else { return }
        let courses = Set(link.courses.filter { $0.subjectID == subject }.map(\.id)), left = Set(notes.map(\.id) + trash.map(\.note.id))
        for i in link.courses.indices where courses.contains(link.courses[i].id) { (link.courses[i].subjectID, link.courses[i].hint) = (nil, nil) }
        for i in link.courses.indices where link.courses[i].lastSubject == subject { link.courses[i].lastSubject = nil }
        link.remembered = link.remembered.filter { $0.value != subject }
        link.files.removeAll { courses.contains($0.course) && $0.note.map { !left.contains($0) } ?? true }
        moodle = link
    }

    /// Deletes one conversation from the history.
    public mutating func removeConversation(_ id: UUID, of subject: UUID) {
        messages.removeAll { $0.subjectID == subject && Chats.id(of: $0) == id }
    }

    /// Puts a file into "Zuletzt gelöscht".
    public mutating func trashNote(_ id: UUID, at now: Date) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        trash.append(TrashedNote(note: notes.remove(at: i), at: now))
    }

    public mutating func restoreNote(_ id: UUID) {
        guard let i = trash.firstIndex(where: { $0.note.id == id }) else { return }
        notes.append(trash.remove(at: i).note)
    }

    /// Takes out what has been deleted for longer than 30 days. The caller removes the files of these.
    public mutating func emptyOldTrash(now: Date) -> [UUID] {
        let old = trash.filter { now.timeIntervalSince($0.at) > TrashedNote.days * 86_400 }.map(\.note.id)
        trash.removeAll { old.contains($0.note.id) }
        return old
    }

    /// Throws when the file cannot be read as app data. Never turn that into empty data silently: the caller
    /// must keep the file (see `unreadableCopyName`) before anything is saved over it.
    public static func decode(_ data: Data) throws -> AppData {
        try JSONDecoder().decode(AppData.self, from: data)
    }

    public enum Opened: Equatable, Sendable {
        case current(AppData)
        /// Written by a newer build: shown as far as this build understands it, never saved over.
        case newer(AppData, version: Int)
    }

    /// Reads a saved file. Throws only when a file of this or an older version is not app data (see `decode`).
    /// A newer file is read as far as possible (empty when nothing fits) and must be opened read-only.
    public static func open(_ raw: Data) throws -> Opened {
        let version = savedSchemaVersion(raw)
        if version > schemaVersion { return .newer((try? decode(raw)) ?? AppData(), version: version) }
        return .current(try decode(raw))
    }

    /// The version a file was written with: 1 when it has none; a value that is not a whole number counts as newer.
    static func savedSchemaVersion(_ raw: Data) -> Int {
        (try? JSONDecoder().decode(VersionProbe.self, from: raw))?.version ?? 1
    }

    struct VersionProbe: Decodable {
        var version = 1
        enum K: String, CodingKey { case schemaVersion }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            guard c.contains(.schemaVersion), (try? c.decodeNil(forKey: .schemaVersion)) != true else { return }
            version = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? Int.max
        }
    }

    /// Name for the copy of a saved file that could not be read: "faecher-unreadable-20261214-223015.json".
    public static func unreadableCopyName(at date: Date, calendar: Calendar = Schedule.germanCalendar()) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ n: Int?) -> String { Schedule.two(n ?? 0) }
        return "faecher-unreadable-\(c.year ?? 0)\(two(c.month))\(two(c.day))-\(two(c.hour))\(two(c.minute))\(two(c.second)).json"
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }
}

/// Decodes an element or nothing, so one bad entry in an array does not fail the array.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

public enum FeedBuilder {
    /// One row for each; when it is a lot, one for each day, and never more than five.
    static func cancelled(_ all: [CancelledLessons], now: Date, schedule: Schedule) -> [FeedItem] {
        var rows = all.map { FeedItem(id: "c-\($0.id)", kind: .cancelled, subjectID: $0.subjectID, title: $0.title, detail: CancellationText.detail($0, now: now, schedule: schedule), date: $0.start, lessonDay: $0.start) }
        guard rows.count > 4 else { return rows }
        rows = Dictionary(grouping: all) { schedule.calendar.startOfDay(for: $0.start) }.sorted { $0.key < $1.key }.flatMap { day, c -> [FeedItem] in
            guard c.count > 1 else { return rows.filter { $0.id == "c-\(c[0].id)" } }
            let n = c.reduce(0) { $0 + $1.count }, names = c.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return [FeedItem(id: "c-\(day.timeIntervalSince1970)", kind: .cancelled, title: "\(n) Stunden entfallen" + (c.allSatisfy(\.isMissing) ? " wohl" : ""),
                             detail: "\(CancellationText.day(day, now, schedule)) · \(names.joined(separator: ", "))", date: day, lessonDay: day)]
        }
        guard rows.count > 5 else { return rows }
        let rest = rows[4...]
        return rows.prefix(4) + [FeedItem(id: "c-rest", kind: .cancelled, title: "An \(rest.count) weiteren Tagen entfällt etwas", detail: "ab \(CancellationText.day(rest[4].date, now, schedule))", date: rest[4].date, lessonDay: rest[4].date)]
    }

    /// Overdue first, then the next 3 days, then what arrived since `since` (imports and notes), newest first.
    public static func build(_ data: AppData, now: Date, since: Date?, schedule: Schedule = Schedule()) -> [FeedItem] {
        var out: [FeedItem] = []
        let name: (UUID?) -> String = { data.subject($0)?.name ?? "Ohne Fach" }

        for d in data.deadlines where schedule.isOverdue(d, now: now) {
            out.append(FeedItem(id: "o-\(d.id)", kind: .overdue, subjectID: d.subjectID, title: d.title,
                                detail: "\(name(d.subjectID)) · \(d.kind.label) · \(schedule.overdueLabel(for: d, now: now))",
                                date: d.due, deadlineID: d.id))
        }
        let soon = data.deadlines.filter {
            !$0.done && !schedule.isOverdue($0, now: now) && schedule.dayDistance(from: now, to: $0.due) <= 3
        }.sorted { $0.due < $1.due }
        for d in soon {
            out.append(FeedItem(id: "s-\(d.id)", kind: .dueSoon, subjectID: d.subjectID, title: d.title,
                                detail: "\(name(d.subjectID)) · \(d.kind.label) · \(schedule.relativeLabel(for: d.due, now: now))",
                                date: d.due, deadlineID: d.id))
        }

        guard let since else { return out }
        out += cancelled(data.cancellations(since: since, now: now, calendar: schedule.calendar), now: now, schedule: schedule)
        var fresh: [FeedItem] = []
        let imported = data.deadlines.filter { $0.source == .calendar && $0.addedAt > since && !$0.done }
        for d in imported.sorted(by: { $0.due < $1.due }).prefix(8) {
            fresh.append(FeedItem(id: "i-\(d.id)", kind: .imported, subjectID: d.subjectID, title: d.title,
                                  detail: "\(name(d.subjectID)) · \(d.kind.label) · \(schedule.shortDate(d))",
                                  date: d.addedAt, deadlineID: d.id))
        }
        // A course brings many files at once: one row for each subject, not one for each file.
        var fromMoodle: [UUID: [Note]] = [:]
        for n in data.notes where n.addedAt > since && n.moodleCourse != nil { fromMoodle[n.subjectID, default: []].append(n) }
        for (subject, notes) in fromMoodle where notes.count > 2 {
            fresh.append(FeedItem(id: "m-\(subject)", kind: .noteAdded, subjectID: subject, title: "\(notes.count) neue Dateien aus Moodle",
                                  detail: name(subject), date: notes.map(\.addedAt).max()!))
        }
        for n in data.notes where n.addedAt > since && (n.moodleCourse == nil || fromMoodle[n.subjectID]!.count <= 2) {
            fresh.append(FeedItem(id: "n-\(n.id)", kind: .noteAdded, subjectID: n.subjectID, title: n.title,
                                  detail: "\(name(n.subjectID)) · neu", date: n.addedAt, noteID: n.id))
        }
        out += fresh.sorted { $0.date > $1.date }
        return out
    }
}
