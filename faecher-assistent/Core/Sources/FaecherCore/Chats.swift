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
    /// The file it was begun beside.
    public var file: UUID?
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
                                questions: all.filter { $0.role == .student }.count, file: sorted.first?.file)
        }.sorted { ($0.last, $0.id.uuidString) > ($1.last, $1.id.uuidString) }
    }
}

/// The chat over all subjects: finds out which subjects a question is about, and looks there first.
public enum EverythingChat {
    /// `notes`: only what the assistant may read. `only`: the subjects the student picked.
    public static func reply(to question: String, previousQuestion: String? = nil, only: [Subject]? = nil, tutor: any SubjectTutor,
                             subjects: [Subject], notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply {
        let hits = SubjectNames.hits(in: question, subjects: subjects)
        let dates = DateQuestion(question, after: previousQuestion, subjects: subjects)
        func about(_ hits: [SubjectNames.Hit]) -> [Subject] { subjects.filter { s in hits.contains { $0.subject.id == s.id } } }
        if dates.isAsked { return dates.answer(about: only ?? about(hits), names: subjects, deadlines: deadlines, now: now) }

        var clear = hits.filter(\.isClear), named = only ?? about(clear)
        // "Und wie geht das?" is still about the subject of the question before.
        if named.isEmpty, let previousQuestion { named = about(SubjectNames.hits(in: previousQuestion, subjects: subjects).filter(\.isClear)) }
        if named.isEmpty, !hits.isEmpty { (clear, named) = await mentioned() }
        let asked = SubjectNames.without(clear, question)

        func ask(_ q: String, _ s: Subject, _ files: [Note]) async -> TutorReply { await tutor.reply(to: q, subject: s, notes: files, deadlines: [], now: now) }
        /// "Was ist wichtig in der Biologie?" names it in a way that could be anything: only when nothing else is found.
        func mentioned() async -> ([SubjectNames.Hit], [Subject]) {
            let r = await NotesSearchTutor(previousQuestion: previousQuestion).reply(to: question, subject: .everything, notes: notes, deadlines: [], now: now)
            return r.sources.isEmpty ? (hits, about(hits)) : ([], [])
        }

        var reply: TutorReply
        if named.isEmpty {
            reply = await ask(question, .everything, notes)
        } else {
            let files = notes.filter { n in named.contains { $0.id == n.subjectID } }, place = named.map(\.name).joined(separator: " und ")
            reply = await ask(asked, named.count == 1 ? named[0] : .everything, files)
            if reply.sources.isEmpty, !Task.isCancelled {
                if !files.isEmpty, isAboutEverything(asked) { return overview(place, files) }
                if only == nil, files.count < notes.count {
                    let others = await ask(asked, .everything, notes.filter { n in !named.contains { $0.id == n.subjectID } })
                    if others.sources.isEmpty {
                        reply.text = "Dazu steht nichts in \(notes.count == 1 ? "deiner Datei" : "deinen \(notes.count) Dateien")."
                    } else {
                        reply = others
                        reply.text = (files.isEmpty ? "Zu \(place) gibt es keine Datei, die der Assistent lesen darf. In anderen Fächern steht:"
                            : "In \(place) steht dazu nichts, aber in anderen Fächern:") + "\n\n" + others.text
                    }
                }
            }
        }
        if reply.sources.isEmpty, dates.couldMean(deadlines) { return dates.answer(about: named, names: subjects, deadlines: deadlines, now: now) }
        return reply
    }

    private static let general: Set<String> = ["wichtig", "wichtige", "wichtigste", "wichtigsten", "lernen", "lerne", "thema", "themen", "stoff", "klausur", "klausuren", "test", "prüfung", "dran", "drankommen",
                                               "kommt", "kommen", "inhalt", "inhalte", "zusammenfassung", "überblick", "steht", "alles", "muss", "soll", "dateien", "notizen", "unterlagen",
                                               "haben", "gemacht", "zuletzt", "letzte", "letzten", "unterricht", "stunde", "weißt", "über", "können", "brauche", "mein", "meine", "meinen", "wiederholen", "vorbereiten"]

    /// "Was ist wichtig?": no word to look for.
    private static func isAboutEverything(_ question: String) -> Bool { NotesSearchTutor.terms(question).allSatisfy(general.contains) }

    private static func overview(_ place: String, _ files: [Note]) -> TutorReply {
        let latest = files.sorted { $0.lastTouched > $1.lastTouched }.prefix(3)
        return TutorReply(text: (files.count == 1 ? "In \(place) liegt 1 Datei." : "In \(place) liegen \(files.count) Dateien\(files.count > 3 ? ", das sind die neuesten" : "").")
                            + " Frag nach einem Begriff daraus, dann suche ich die Stelle.",
                          sources: latest.map { $0.title.isEmpty ? "Ohne Titel" : $0.title }, refs: latest.map { SourceRef(note: $0.id, page: nil) })
    }
}
