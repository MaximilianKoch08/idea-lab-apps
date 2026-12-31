import Foundation

public struct TutorReply: Equatable, Sendable {
    public var text: String
    /// Citations ("Folien Analysis, S. 4"); for model answers numbered like the markers in the text ("[1] …").
    public var sources: [String]
    public var origin: ReplyOrigin
    /// Model answers: for each source, the line of the notes that carries it, so the student can compare.
    public var quotes: [String]
    public var read: ReadReport?
    /// Where the sources lead, one for each.
    public var refs: [SourceRef]

    public init(text: String, sources: [String], quotes: [String] = [], origin: ReplyOrigin = .notes, read: ReadReport? = nil, refs: [SourceRef] = []) {
        self.read = read
        self.refs = refs
        self.text = text
        self.sources = sources
        self.quotes = quotes
        self.origin = origin
    }
}

/// Where an answer came from, so the chat can label it.
public enum ReplyOrigin: String, Codable, Sendable {
    /// The notes search or the dates (no model).
    case notes
    /// Written by the on-device model from numbered passages of the notes, citations checked.
    case model
    /// The model answered, but nothing in its answer is backed by the notes: this is the search instead.
    case notesAfterModel
    /// The model was asked and failed (an error, no answer at all): this is the search instead.
    case notesAfterModelError
}

/// Answers a question about one subject, using only that subject's notes and deadlines.
/// The real model plugs in here once Max has decided on the API key and budget.
public protocol SubjectTutor: Sendable {
    func reply(to question: String, subject: Subject, notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply
}

/// Offline stand-in: finds the passages in the student's own notes that share the most words with the question.
/// It never invents content, and says plainly when the notes don't cover the question.
public struct NotesSearchTutor: SubjectTutor {
    /// The question before this one, when this one leans on it (`FollowUp.context`).
    public var previousQuestion: String?

    public init(previousQuestion: String? = nil) {
        self.previousQuestion = previousQuestion
    }

    static let stopwords: Set<String> = [
        "der", "die", "das", "und", "oder", "ein", "eine", "einen", "ist", "sind", "was", "wie", "wo", "wann", "warum",
        "ich", "du", "mir", "mich", "man", "zu", "im", "in", "am", "an", "auf", "mit", "von", "für", "den", "dem", "des",
        "nicht", "auch", "noch", "bei", "es", "sich", "wird", "werden", "kann", "erklär", "erkläre", "erklären", "bitte",
        "mal", "nochmal", "genau", "welche", "welcher", "welches", "welchen", "welchem", "macht", "machen", "oft", "geht",
        "funktioniert", "beim", "wenn", "dass", "eigentlich", "heißt", "bedeutet", "gibt", "habe", "hab", "wir", "uns", "zum", "zur",
    ]

    static func terms(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.letters.union(.decimalDigits).inverted)
            .filter { $0.count >= 3 && !stopwords.contains($0) }
    }

    /// Crude German stemming so "Ableitungen", "Ableitung" and "ableiten" find each other.
    static func stem(_ w: String) -> String {
        for suffix in ["ungen", "ung", "en", "er", "es", "e", "n", "s"] where w.count > suffix.count + 3 && w.hasSuffix(suffix) {
            return String(w.dropLast(suffix.count))
        }
        return w
    }

    struct Passage {
        var note: Note
        var text: String
        var line: Int
        /// One or two lines below a heading ("Tangentengleichung"), which is what the student is after.
        var below: [String] = []

        var shown: String { ([text] + below).joined(separator: "\n   ") }
    }

    /// A few words without a full stop or a formula: a heading, on its own no answer.
    static func isHeading(_ line: String) -> Bool {
        line.count <= 40 && line.split(separator: " ").count <= 4 && !line.contains("=") && line.last.map { !".!?;,".contains($0) } == true
    }

    static func passages(_ notes: [Note]) -> [Passage] {
        notes.flatMap { n -> [Passage] in
            let lines = n.body.components(separatedBy: "\n").map { ListEditing.withoutSign($0).trimmingCharacters(in: .whitespaces) }
            return lines.enumerated().compactMap { i, text in
                guard text.count > 12 else { return nil }
                var below: [String] = []
                if isHeading(text) {
                    for j in lines.indices.dropFirst(i + 1) where !lines[j].isEmpty {
                        guard below.count < 2, n.page(forLine: j) == n.page(forLine: i), below.isEmpty || !isHeading(lines[j]) else { break }
                        below.append(lines[j])
                    }
                }
                return Passage(note: n, text: text, line: i, below: below)
            }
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
        var words = terms(question)
        // "Wie stelle ich die Gleichung auf?" is not about "an der Stelle 1".
        if question.range(of: #"\bstell(e|t|en|st)\s+(ich|man|du|wir)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            words.removeAll { ["stelle", "stellt", "stellen", "stellst"].contains($0) }
        }
        return Set(words.map(stem))
    }

    /// Weighs the question's words by how rare they are in the notes: in a Kettenregel note, "Fehler" says more about
    /// what is asked than "Kettenregel". A word in the note's title counts half as much as one in the text.
    struct Ranking {
        let weights: [String: Double]

        /// `context`: words of the question before, which count half.
        init(_ qTerms: Set<String>, context: Set<String> = [], texts: [String]) {
            let all = qTerms.union(context)
            var df: [String: Int] = [:]
            for t in texts {
                let there = Set(terms(t).map(stem))
                for q in all where Ranking.match(q, in: there) > 0 { df[q, default: 0] += 1 }
            }
            var w: [String: Double] = [:]
            for q in all {
                w[q] = log(1 + Double(max(texts.count, 1)) / Double(max(df[q] ?? 0, 1))) * (qTerms.contains(q) ? 1 : 0.5)
            }
            weights = w
        }

        func sum(_ s: String) -> Double {
            let there = Set(terms(s).map(stem))
            return weights.reduce(0) { $0 + $1.value * Ranking.match($1.key, in: there) }
        }

        /// 1 for the word itself, less for a German compound that starts or ends with it: "Tangente" and "Gleichung"
        /// both find "Tangentengleichung". Short words don't, or "Test" would find "Protest".
        static func match(_ q: String, in words: Set<String>) -> Double {
            if words.contains(q) { return 1 }
            guard q.count >= 5 else { return 0 }
            return words.contains { $0.count >= q.count + 3 && ($0.hasPrefix(q) || $0.hasSuffix(q)) } ? 0.6 : 0
        }

        func score(text: String, title: String) -> Double { sum(text) + sum(title) / 2 }
    }

    /// Lines weaker than this share of the best one are left out.
    static let weakest = 0.7

    /// The search alone: the best three lines of the notes, or a plain "nothing there".
    func notesReply(to question: String, subject: Subject, notes: [Note], intro: String = "Aus deinen Dateien:") -> TutorReply {
        let qTerms = NotesSearchTutor.queryTerms(question)
        let context = previousQuestion.map(NotesSearchTutor.queryTerms) ?? []
        guard !qTerms.isEmpty || !context.isEmpty else {
            return TutorReply(text: "Frag nach einem Begriff aus deinen Dateien, zum Beispiel „Was ist die Kettenregel?“.", sources: [])
        }
        let all = NotesSearchTutor.passages(notes)
        let ranking = Ranking(qTerms, context: context, texts: all.map(\.text))
        var scored = all.enumerated().map { i, p in (p, ranking.score(text: p.text, title: p.note.title), i) }
            .filter { ranking.sum($0.0.text) > 0 }
        // Only titles match ("Klausurstoff"): then the lines of that note.
        if scored.isEmpty {
            scored = all.enumerated().map { i, p in (p, ranking.score(text: p.text, title: p.note.title), i) }.filter { $0.1 > 0 }
        }
        scored.sort { ($0.1, -$0.2) > ($1.1, -$1.2) }
        if let best = scored.first?.1 { scored.removeAll { $0.1 < best * NotesSearchTutor.weakest } }

        guard !scored.isEmpty else {
            if notes.isEmpty {
                if subject.isEverything {
                    return TutorReply(text: "Du hast noch keine Dateien. Leg in einem Fach unter „Dateien“ ein Heft an oder füg ein Skript hinzu, dann suche ich darin.", sources: [])
                }
                return TutorReply(text: "Zu \(subject.name) hast du noch keine Dateien. Leg unter „Dateien“ ein Heft an oder füg ein Skript hinzu, dann suche ich darin.", sources: [])
            }
            let where_ = notes.count == 1 ? "deiner Datei" : "deinen \(notes.count) Dateien"
            return TutorReply(text: "Dazu steht nichts in \(where_)\(subject.isEverything ? "" : " zu \(subject.name)").", sources: [])
        }
        let top = Array(scored.prefix(3))
        // A line already shown under its heading is not listed again.
        let under = Set(top.flatMap { $0.0.below })
        let lines = top.filter { !under.contains($0.0.text) }.map { "• " + $0.0.shown }
        var titles: [String] = [], refs: [SourceRef] = []
        for p in top.map(\.0) {
            let ref = SourceRef(note: p.note.id, page: NotesSearchTutor.page(note: p.note, line: p.line))
            guard !refs.contains(ref) else { continue }
            refs.append(ref)
            titles.append(NotesSearchTutor.citation(p))
        }
        let read = ReadReport(files: Set(top.map(\.0.note.id)).count, allFiles: notes.count, words: lines.reduce(0) { $0 + ReadReport.words($1) - 1 },
                              allWords: notes.reduce(0) { $0 + ReadReport.words($1.body) })
        return TutorReply(text: intro + "\n" + lines.joined(separator: "\n"), sources: titles, read: read, refs: refs)
    }
}

extension TutorReply {
    /// "Nothing there" is only true when everything was looked at: says what was not.
    public mutating func explainGaps(unread: Int, allSwitchedOff: Bool, subject: Subject) {
        if allSwitchedOff, sources.isEmpty, text.contains("noch keine Dateien") {
            text = "Alle Dateien\(subject.isEverything ? "" : " in \(subject.name)") sind für den Assistenten gesperrt. Halte unter „Dateien“ eine gedrückt, um sie freizugeben."
        } else if unread > 0, !text.isEmpty {
            text += "\n\n(" + (unread == 1 ? "1 Seite wird" : "\(unread) Seiten werden") + " noch gelesen. Frag gleich noch einmal, dann zählt das mit.)"
        }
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

    /// Which kinds a word asks for. "fällig" or "Termin" ask for whatever is next.
    static func kinds(_ words: [String]) -> [DeadlineKind] {
        var out: [DeadlineKind] = []
        func add(_ k: DeadlineKind) { if !out.contains(k) { out.append(k) } }
        for w in words {
            if w.hasSuffix("klausur") || w.hasSuffix("klausuren") || w.hasPrefix("prüfung") || w == "klassenarbeit" || w == "kursarbeit" { add(.klausur) }
            if w == "test" || w == "tests" || w == "lzk" || w == "vokabeltest" { add(.test) }
            if w == "referat" || w == "präsentation" || w == "vortrag" { add(.referat) }
            if w == "hausaufgabe" || w == "hausaufgaben" { add(.hausaufgabe) }
            if w == "abgabe" || w == "abgaben" || w == "facharbeit" { add(.abgabe) }
        }
        // "Wann muss ich das abgeben?" can be both; "Wann schreiben wir?" is a Klausur or a test.
        if out.isEmpty, words.contains("abgeben") { out = [.abgabe, .hausaufgabe] }
        if out.isEmpty, words.contains("schreiben") { out = [.klausur, .test] }
        return out
    }

    static func words(_ question: String) -> [String] {
        question.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    static let deadlineWords: Set<String> = [
        "klausur", "klausuren", "test", "tests", "vokabeltest", "lzk", "abgabe", "abgaben", "abgeben", "referat",
        "präsentation", "vortrag", "hausaufgabe", "hausaufgaben", "prüfung", "prüfungen", "klassenarbeit",
        "kursarbeit", "facharbeit", "fällig", "deadline", "deadlines", "termin", "termine",
    ]

    /// "Was steht diese Woche an?", "Welche Klausuren stehen an?"
    static func isWhatIsComing(_ words: [String]) -> Bool { words.last == "an" && (words.contains("steht") || words.contains("stehen")) }

    public static func classify(_ question: String) -> Kind {
        let words = words(question)
        let namesDeadline = words.contains { w in
            deadlineWords.contains(w) || w.hasSuffix("klausur") || w.hasSuffix("termin") || w.hasSuffix("termine")
        }
        if namesDeadline, words.contains(where: { $0.hasPrefix("nächst") }) { return .dates }
        if isWhatIsComing(words) { return .dates }
        if zip(words, words.dropFirst()).contains(where: { $0 == ("schreiben", "wir") }) { return .dates }
        if words.contains(where: { ["termin", "termine", "deadline", "deadlines"].contains($0) || $0.hasSuffix("termin") }) {
            return .dates
        }
        guard words.contains("wann") else { return .content }
        return namesDeadline ? .dates : .maybeDates
    }

    /// The next open deadline of the kind the question names. Without one of that kind it says so and names the next
    /// deadline of any kind. "kein Termin" for a "wann" question without any, nil when the question should go on to
    /// the notes.
    public static func answer(_ question: String, subject: Subject, deadlines: [Deadline], now: Date) -> TutorReply? {
        let words = words(question)
        let schedule = Schedule()
        let open = deadlines.filter { !$0.done && !schedule.isOverdue($0, now: now) }.sorted { $0.due < $1.due }
        func line(_ d: Deadline) -> String {
            "\(d.kind.label) „\(d.title)“: \(schedule.shortDate(d)), \(schedule.relativeLabel(for: d.due, now: now))."
        }
        let wanted = kinds(words)
        // "Welche Termine stehen an?": more than one.
        if isWhatIsComing(words) || words.contains(where: { ["termine", "deadlines", "abgaben", "tests", "hausaufgaben", "prüfungen"].contains($0) || $0.hasSuffix("klausuren") }) {
            let these = open.filter { wanted.isEmpty || wanted.contains($0.kind) }
            if these.count > 1 {
                let rest = these.count - 5
                return TutorReply(text: "Als Nächstes:\n" + these.prefix(5).map { "• " + line($0) }.joined(separator: "\n")
                    + (rest > 0 ? "\n\nDanach noch \(rest) unter „Termine“." : ""), sources: [])
            }
        }
        if let next = open.first(where: { wanted.isEmpty || wanted.contains($0.kind) }) {
            return TutorReply(text: line(next), sources: [])
        }
        if let next = open.first {
            let missing = wanted.map { k -> String in
                switch k {
                case .test, .referat: return "kein \(k.label)"
                default: return "keine \(k.label)"
                }
            }.joined(separator: " und ")
            return TutorReply(text: "\(subject.isEverything ? "Gerade ist" : "In \(subject.name) ist gerade") \(missing) eingetragen. Als Nächstes: \(line(next))", sources: [])
        }
        if words.contains("wann") || words.contains(where: { $0.hasPrefix("nächst") }) || isWhatIsComing(words) {
            return TutorReply(text: subject.isEverything ? "Gerade steht kein Termin an." : "In \(subject.name) steht gerade kein Termin an.", sources: [])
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
