import Foundation

/// The file on the screen while the assistant beside it is asked. It comes first; other files only when it does not help.
public struct OpenFile: Equatable, Sendable {
    public var note: UUID
    /// The page on the screen, from 1.
    public var page: Int?
    /// "Nur diese Datei".
    public var isAlone: Bool

    public init(note: UUID, page: Int? = nil, isAlone: Bool = false) {
        self.note = note
        self.page = page
        self.isAlone = isAlone
    }

    /// For tutors that get their files handed: first this one, then the others.
    public static func reply(to question: String, open: OpenFile?, tutor: any SubjectTutor, subject: Subject, notes: [Note], now: Date) async -> TutorReply {
        guard let open, let file = notes.first(where: { $0.id == open.note }) else {
            return await tutor.reply(to: question, subject: subject, notes: notes, deadlines: [], now: now)
        }
        let others = open.isAlone ? [] : notes.filter { $0.id != file.id }
        let name = file.title.isEmpty ? "dieser Datei" : "„\(file.title)“"
        // "Worum geht es hier?" has no word to look for: then it is about the page itself.
        let words = NotesSearchTutor.terms(question), isAboutPage = !words.isEmpty && words.allSatisfy(aboutThis.contains)
        if isAboutPage, let model = tutor as? GroundedTutor, let r = await model.reply(aboutPage: open.page, of: file, question: question, subject: subject) { return r }
        if isAboutPage, let text = page(open.page, of: file, isModel: tutor is GroundedTutor) { return text }
        var reply = await tutor.reply(to: question, subject: subject, notes: [file], deadlines: [], now: now)
        guard reply.sources.isEmpty, !Task.isCancelled else {
            // The model names how little it read of everything; the search only says what it went through.
            if reply.origin == .model {
                reply.read?.allFiles = notes.count
                reply.read?.allWords = notes.reduce(0) { $0 + ReadReport.words($1.body) }
            }
            return reply
        }
        guard !others.isEmpty else {
            if !file.body.isEmpty { reply.text = "In \(name) steht dazu nichts." + (open.isAlone && notes.count > 1 ? " Erlaub dem Assistenten unten auch die anderen Dateien, dann sucht er dort." : "") }
            return reply
        }
        var more = await tutor.reply(to: question, subject: subject, notes: others, deadlines: [], now: now)
        if more.sources.isEmpty {
            more.text = "Dazu steht nichts in \(name) und auch nichts in \(others.count == 1 ? "deiner anderen Datei" : "deinen \(others.count) anderen Dateien")\(subject.isEverything ? "" : " zu \(subject.name)")."
        } else {
            more.text = "In \(name) steht dazu nichts, aber in \(others.count == 1 ? "deiner anderen Datei" : "anderen Dateien"):\n\n" + more.text
        }
        return more
    }

    private static let aboutThis: Set<String> = ["wichtig", "wichtige", "wichtigste", "wichtigsten", "worum", "fass", "fasse", "zusammen", "zusammenfassung", "zusammenfassen", "seite", "datei", "heft", "notiz", "notizen",
                                                 "hier", "diese", "dieser", "dieses", "diesem", "überblick", "erklär", "erkläre", "erklären", "inhalt", "thema", "steht", "drin", "alles", "sag", "dazu", "verstehe", "kurz", "knapp", "geht", "aufgeschlagene", "offene", "sätzen", "stichpunkten"]

    private static func page(_ n: Int?, of file: Note, isModel: Bool) -> TutorReply? {
        let pages = FileSearch.pages(of: file), many = (file.pageCount ?? 1) > 1
        guard let page = pages.first(where: { $0.page == n }) ?? (many && n != nil ? nil : pages.first) else { return nil }
        let lines = page.lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let title = file.title.isEmpty ? "Ohne Titel" : file.title
        return TutorReply(text: "\(isModel ? "Das konnte Apple Intelligence gerade nicht zusammenfassen." : "Zusammenfassen und erklären kann die Suche ohne KI nicht.") \(many ? "Auf dieser Seite" : "Hier") steht:\n" + lines.prefix(6).map { "• " + $0 }.joined(separator: "\n") + (lines.count > 6 ? "\n…" : ""),
                          sources: [title + (many ? ", S. \(page.page)" : "")], refs: [SourceRef(note: file.id, page: many ? page.page : nil)])
    }
}
