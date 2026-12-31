import Foundation

extension Subject {
    /// Stands for "alle Fächer" where a chat needs a subject. Never in the list of subjects.
    public static let everything = Subject(id: UUID(uuidString: "FAEC4E12-0000-4000-8000-000000000001")!, name: "allen Fächern", short: "∗")
    public var isEverything: Bool { id == Subject.everything.id }
}

/// One conversation in the history of a chat, named after its first question.
public struct Conversation: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var last: Date
    public var questions: Int
}

public enum Chats {
    /// Messages from before there was a history belong to one conversation per subject, with the subject's id.
    public static func id(of m: ChatMessage) -> UUID { m.chat ?? m.subjectID }

    /// The conversations of a subject, the latest first.
    public static func conversations(of subject: UUID, in messages: [ChatMessage]) -> [Conversation] {
        Dictionary(grouping: messages.filter { $0.subjectID == subject }, by: id(of:)).map { id, all in
            let sorted = all.sorted { $0.at < $1.at }
            let first = sorted.first { $0.role == .student }?.text ?? sorted.first?.text ?? ""
            let line = first.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return Conversation(id: id, title: line.count > 90 ? String(line.prefix(89)) + "…" : line, last: sorted.last!.at,
                                questions: all.filter { $0.role == .student }.count)
        }.sorted { ($0.last, $0.id.uuidString) > ($1.last, $1.id.uuidString) }
    }
}

/// The chat over all subjects: which subject a question names, and what the assistant then looks at.
public enum EverythingChat {
    /// "Matheklausur": a subject's name with one of these behind it.
    private static let tails = ["klausur", "klausuren", "test", "tests", "arbeit", "abgabe", "referat", "hausaufgabe", "hausaufgaben",
                                "heft", "unterricht", "skript", "folien", "blatt", "übungsblatt", "prüfung", "note", "noten", "dateien", "termin", "termine"]
    private static let before: Set<String> = ["in", "im", "für", "aus", "zu", "von", "fach", "bei"]
    private static let articles: Set<String> = ["der", "dem", "den", "die", "das", "meinem", "meinen", "meiner", "meine"]

    /// Subjects the question is about. A bare word is not enough for a question about content: "Was heißt das auf
    /// Deutsch?" asks nothing about the subject Deutsch. For dates it is ("Wann schreiben wir Deutsch?").
    public static func named(in question: String, subjects: [Subject]) -> [Subject] {
        let words = CalendarImporter.tokens(question)
        let isDate = DateQuestion.classify(question) != .content
        return subjects.filter { s in
            CalendarImporter.keywords(for: s).contains { k in
                let parts = CalendarImporter.tokens(k)
                guard parts.joined().count >= 3 else { return false }
                if parts.count == 1, k.count >= 3, words.contains(where: { w in w.hasPrefix(parts[0]) && tails.contains(String(w.dropFirst(parts[0].count))) }) { return true }
                guard let at = words.indices.first(where: { Array(words[$0...].prefix(parts.count)) == parts }) else { return false }
                if isDate || parts.count > 1 { return true }
                var i = at - 1
                if i >= 0, articles.contains(words[i]) { i -= 1 }
                return i >= 0 && before.contains(words[i])
            }
        }
    }

    /// Answers from the subjects a question is about. When their files say nothing, all the others are looked at too.
    /// `notes`: only what the assistant may read.
    public static func reply(to question: String, previousQuestion: String? = nil, only: [Subject]? = nil, tutor: any SubjectTutor,
                             subjects: [Subject], notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply {
        let s = scope(question, previousQuestion: previousQuestion, only: only, subjects: subjects, notes: notes, deadlines: deadlines)
        let first = await tutor.reply(to: question, subject: s.subject, notes: s.notes, deadlines: s.deadlines, now: now)
        guard only == nil, first.sources.isEmpty, s.notes.count < notes.count, DateQuestion.classify(question) == .content, !Task.isCancelled else { return first }
        return await tutor.reply(to: question, subject: .everything, notes: notes, deadlines: deadlines, now: now)
    }

    /// Files and deadlines for one question: those of the subjects it names (or the question before it, or `only`),
    /// otherwise all. Deadlines say whose they are.
    static func scope(_ question: String, previousQuestion: String? = nil, only: [Subject]? = nil, subjects: [Subject],
                             notes: [Note], deadlines: [Deadline]) -> (subject: Subject, notes: [Note], deadlines: [Deadline]) {
        var about = only ?? named(in: question, subjects: subjects)
        if about.isEmpty, let previousQuestion { about = named(in: previousQuestion, subjects: subjects) }
        let named = Set(about.map(\.id))
        func pick<T>(_ all: [T], _ subject: (T) -> UUID?) -> [T] {
            named.isEmpty ? all : all.filter { subject($0).map(named.contains) == true }
        }
        let files = pick(notes) { $0.subjectID }
        let dates = pick(deadlines) { $0.subjectID }.map { d -> Deadline in
            guard let s = subjects.first(where: { $0.id == d.subjectID }), !d.title.lowercased().contains(s.name.lowercased()) else { return d }
            var d = d
            d.title = "\(s.name): \(d.title)"
            return d
        }
        let isNothing = files.isEmpty && only == nil
        // Without files there the search says what it looked at instead ("in deinen 7 Dateien"); a date is still that subject's.
        let one = about.count == 1 && (!isNothing || DateQuestion.classify(question) != .content)
        return (one ? about[0] : .everything, isNothing ? notes : files, dates)
    }
}
