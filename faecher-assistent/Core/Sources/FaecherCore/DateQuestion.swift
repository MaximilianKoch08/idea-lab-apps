import Foundation

/// Questions about dates ("Wann ist die nächste Klausur?", "Was steht morgen an?") are answered from the deadlines,
/// never from the notes or a model. Matched by whole words, so "Determinante" or "Wer gewann …" are not date questions.
public struct DateQuestion: Sendable {
    public enum Kind: Equatable, Sendable {
        /// Clearly about a deadline: answered from the deadlines.
        case dates
        /// "Wann …" without a deadline word: could be subject matter ("Wann begann die Weimarer Republik?").
        case maybeDates
        case content
    }

    public let kind: Kind
    var kinds: [DeadlineKind]
    var isList: Bool
    var isOverdue: Bool
    /// Words that belong neither to the asking nor to a subject: a topic, a teacher, a subject that is not in the app.
    let rest: [Rest]
    private var timeWords: [String]

    struct Rest: Hashable, Sendable { var word: String; var shown: String; var isName: Bool }

    /// `after`: the question before, when this one leans on it: "Und in Englisch?" after "Wann ist die Matheklausur?".
    /// `subjects`: whose names are not a topic.
    public init(_ question: String, after previous: String? = nil, subjects: [Subject] = []) {
        let words = Self.words(question)
        let hits = SubjectNames.hits(in: question, subjects: subjects)
        rest = Self.rest(question, without: hits)
        timeWords = words
        kinds = Self.kinds(words)
        isList = Self.isList(words)
        isOverdue = words.contains { ["überfällig", "überfällige", "verpasst", "versäumt"].contains($0) }
        var kind = Self.classify(question)
        if kind != .dates, !Self.asksAboutContent(words) {
            let time = TimeSpan.isNamed(words)
            // "Klausur in Kunst?", "Matheklausur?", "Was ist morgen?"
            if words.first.map(Self.isDeadlineWord) == true, words.count <= 6, rest.count <= 2 { kind = .dates }
            if time, rest.isEmpty { kind = .dates }
            if kind == .maybeDates, rest.isEmpty { kind = .dates }
            if kind != .dates, let previous, rest.isEmpty || (rest.count == 1 && words.count <= 4), !hits.isEmpty || time || !kinds.isEmpty || !rest.isEmpty {
                let before = DateQuestion(previous, subjects: subjects)
                if before.kind == .dates {
                    kind = .dates
                    if kinds.isEmpty { kinds = before.kinds }
                    if !time { timeWords = before.timeWords }
                    isList = isList || before.isList
                    isOverdue = isOverdue || before.isOverdue
                }
            }
        }
        self.kind = kind
    }

    public var isAsked: Bool { kind == .dates }

    /// "Wann ist Effi Briest dran?": nothing in the files, but everything asked for is in the title of a deadline.
    public func couldMean(_ deadlines: [Deadline]) -> Bool {
        kind == .maybeDates && !rest.isEmpty && deadlines.contains { d in rest.allSatisfy { Self.matches(d, $0.word) } }
    }

    // MARK: Reading the question

    /// Which kinds a word asks for. "fällig" or "Termin" ask for whatever is next.
    static func kinds(_ words: [String]) -> [DeadlineKind] {
        var out: [DeadlineKind] = []
        func add(_ k: DeadlineKind) { if !out.contains(k) { out.append(k) } }
        for w in words.map(short) {
            if w.hasSuffix("klausur") || w.hasSuffix("klausuren") || w.hasPrefix("prüfung") || ["klassenarbeit", "klassenarbeiten", "kursarbeit", "kursarbeiten"].contains(w) { add(.klausur) }
            if w == "test" || w == "tests" || w == "lzk" || w == "vokabeltest" { add(.test) }
            if w == "referat" || w == "referate" || w == "präsentation" || w == "vortrag" { add(.referat) }
            if w == "hausaufgabe" || w == "hausaufgaben" || w == "hausi" || w == "hausis" { add(.hausaufgabe) }
            if w == "abgabe" || w == "abgaben" || w == "facharbeit" { add(.abgabe) }
        }
        // "Wann muss ich das abgeben?" can be both; "Wann schreiben wir?" is a Klausur or a test.
        if out.isEmpty, words.contains("abgeben") { out = [.abgabe, .hausaufgabe] }
        if out.isEmpty, isWriting(words) { out = [.klausur, .test] }
        if out.isEmpty, isHomework(words) { out = [.hausaufgabe] }
        return out
    }

    static func words(_ question: String) -> [String] {
        question.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    static let deadlineWords: Set<String> = [
        "klausur", "klausuren", "test", "tests", "vokabeltest", "lzk", "abgabe", "abgaben", "abgeben", "referat", "referate",
        "präsentation", "vortrag", "hausaufgabe", "hausaufgaben", "hausi", "hausis", "prüfung", "prüfungen", "klassenarbeit", "klassenarbeiten",
        "kursarbeit", "kursarbeiten", "facharbeit", "fällig", "deadline", "deadlines", "termin", "termine",
    ]
    static func isDeadlineWord(_ w: String) -> Bool {
        deadlineWords.contains(w) || ["klausur", "klausuren", "termin", "termine"].contains { w.hasSuffix($0) } || short(w) != w
    }
    private static let longTails = ["tests", "test", "abgaben", "abgabe", "referate", "referat", "hausaufgaben", "hausaufgabe", "prüfungen", "prüfung", "klausuren", "klausur", "termine", "termin"]
    /// "physiktest" → "test": the subject in front is found on its own. "Protest" stays what it is.
    private static func short(_ w: String) -> String {
        longTails.first { t in w.hasSuffix(t) && SubjectNames.isSchoolSubject(String(w.dropLast(t.count))) } ?? w
    }

    /// What is in the exam, how something is done: not a question for the calendar, whatever else it names.
    private static let contentWords: Set<String> = [
        "wie", "warum", "wieso", "weshalb", "wer", "dran", "drankommen", "drankommt", "thema", "themen", "stoff", "inhalt", "lernen", "lerne", "üben",
        "lösen", "löse", "lösung", "erklär", "erkläre", "berechne", "berechnet", "wichtig", "bedeutet", "heißt", "vorkommen", "gliederung", "note", "noten",
    ]
    private static func isCount(_ words: [String]) -> Bool { words.first == "wieviele" || words.first == "wie" && words.count > 1 && ["viele", "lange"].contains(words[1]) }
    static func asksAboutContent(_ words: [String]) -> Bool { !isCount(words) && words.contains(where: contentWords.contains) }

    /// "Schreiben wir morgen Mathe?", "Wann schreibe ich Bio?"
    private static func isWriting(_ words: [String]) -> Bool {
        zip(words, words.dropFirst()).contains { ["schreiben", "schreibe", "schreib"].contains($0) && ["wir", "ich"].contains($1) }
    }
    /// "Was habe ich in Mathe auf?"
    private static func isHomework(_ words: [String]) -> Bool {
        words.last == "auf" && zip(words, words.dropFirst()).contains { ["habe", "hab", "haben"].contains($0) && ["wir", "ich"].contains($1) }
    }

    /// "Was steht an?", "Was steht diese Woche in Mathe an?", but not "Was steht an der Tafel?".
    static func isWhatIsComing(_ words: [String]) -> Bool {
        guard let first = words.first, ["was", "welche", "welcher", "steht", "stehen", "und"].contains(first),
              let verb = words.firstIndex(where: { $0 == "steht" || $0 == "stehen" }), let an = words[verb...].firstIndex(of: "an") else { return false }
        guard an + 1 < words.count else { return true }
        return ["in", "diese", "nächste", "heute", "morgen", "übermorgen", "am", "im", "für", "bis", "bei", "und", "als", "demnächst"].contains(words[an + 1])
    }

    private static func isList(_ words: [String]) -> Bool {
        let first = words.first ?? ""
        return isWhatIsComing(words) || isHomework(words) || isCount(words) || first == "was" || first.hasPrefix("welche") || words.contains {
            ["termine", "deadlines", "abgaben", "tests", "referate", "hausaufgaben", "hausis", "prüfungen", "klassenarbeiten", "kursarbeiten"].contains($0) || $0.hasSuffix("klausuren")
                || $0.hasPrefix("überfällig")
        }
    }

    public static func classify(_ question: String) -> Kind {
        let words = words(question), first = words.first ?? ""
        let namesDeadline = words.contains(where: isDeadlineWord), how = ["wie", "warum", "wieso", "weshalb"].contains(first) && !isCount(words)
        if namesDeadline, words.contains(where: { $0.hasPrefix("nächst") }), !asksAboutContent(words) { return .dates }
        if isWriting(words), !how { return .dates }
        if words.contains(where: { ["termin", "termine", "deadline", "deadlines"].contains($0) || $0.hasSuffix("termin") }) { return .dates }
        if isWhatIsComing(words) || words.contains(where: { $0.hasPrefix("überfällig") }) { return .dates }
        if words.contains("wann") { return namesDeadline ? .dates : .maybeDates }
        guard !asksAboutContent(words) else { return .content }
        let time = TimeSpan.isNamed(words), me = words.contains { ["ich", "wir"].contains($0) }
        if words.contains("fällig") || isHomework(words) { return .dates }
        // "Was muss ich morgen abgeben?", "Was muss ich bis Montag machen?"
        if first == "was", words.contains("abgeben") && me || time && me && words.contains(where: { ["machen", "erledigen", "tun"].contains($0) }) { return .dates }
        if first == "was" { return namesDeadline && time ? .dates : .content }
        // "Welche Klausuren habe ich noch?", "Habe ich morgen einen Test?"
        if namesDeadline, isCount(words) || first.hasPrefix("welche") || ["habe", "hab", "haben", "gibt", "ist", "sind", "kommt", "muss"].contains(first),
           time || me || words.contains(where: { ["noch", "offen", "gibt", "bis", "uhr"].contains($0) }) || words.last == "auf" { return .dates }
        return .content
    }

    private static let filler: Set<String> = [
        "heute", "morgen", "übermorgen", "woche", "wochen", "wochenende", "monat", "jahr", "tag", "tage", "tagen", "uhr", "diese", "dieser", "diesen", "dieses",
        "muss", "müssen", "soll", "sollen", "will", "steht", "stehen", "schreibe", "schreiben", "schreib", "fällig", "überfällig", "überfällige", "verpasst", "versäumt",
        "offen", "offene", "offenen", "haben", "hast", "hatte", "bis", "viele", "lange", "wieviele", "denn", "als", "danach", "davor", "überhaupt", "insgesamt", "alles", "alle", "allen", "aller",
        "etwas", "nichts", "fach", "fächer", "fächern", "kommt", "kommen", "kommende", "kommenden", "kommender", "erste", "ersten", "letzte", "letzten", "sein", "findet", "statt", "los", "dann", "jetzt",
        "bald", "demnächst", "endlich", "schon", "wieder", "weit", "mein", "meine", "meinem", "meinen", "meiner", "unser", "unsere", "unseren", "wirklich", "einen", "einer", "keine", "keinen",
        "erledigen", "tun", "dieses", "aus", "vor", "nach", "seit", "wäre", "war", "waren", "hier", "dort", "das", "sag", "zeig", "zeige", "gib", "liste",
    ]
    /// "Probeklausur": no subject in front.
    private static let plainFronts: Set<String> = ["probe", "abschluss", "nachschreib", "nachhol", "vor", "zwischen", "end", "semester", "abi", "abitur", "übungs", "modul", "teil", "nachschreibe", "wiederholungs", "abgabe", "prüfungs"]

    static func rest(_ question: String, without hits: [SubjectNames.Hit]) -> [Rest] {
        var out: [Rest] = []
        for (i, t) in SubjectNames.tokens(question).enumerated() where !hits.contains(where: { $0.range.contains(i) }) {
            var w = t.lower, isName = i > 0 && t.text.first?.isUppercase == true
            if !deadlineWords.contains(w), let tail = longTails.first(where: { w.hasSuffix($0) && w.count > $0.count + 1 }), short(w) != w || w.hasSuffix("klausur") || w.hasSuffix("klausuren") {
                w = String(w.dropLast(tail.count))
                if plainFronts.contains(w) { continue }
                isName = true
            }
            if TimeSpan.weekdays.contains(w) || TimeSpan.months.contains(w) || w.hasPrefix("nächst") || deadlineWords.contains(w) || filler.contains(w)
                || NotesSearchTutor.stopwords.contains(w) || w.count < 3 && !isName || w.allSatisfy(\.isNumber) { continue }
            out.append(Rest(word: w, shown: w == t.lower ? String(t.text) : w, isName: isName || SubjectNames.isSchoolSubject(w)))
        }
        return out
    }

    private static func matches(_ d: Deadline, _ word: String) -> Bool {
        let stem = NotesSearchTutor.stem(word)
        return CalendarImporter.tokens(d.title).contains { $0.hasPrefix(stem) || stem.count >= 5 && $0.contains(stem) }
    }

    // MARK: Answering

    /// The next open deadline of the kind the question names, or a list. Without one of that kind (or in that time) it
    /// says so and names the next one. `about`: the subjects asked about, empty for all; `names`: says whose a deadline is.
    public func answer(about: [Subject] = [], names: [Subject] = [], deadlines all: [Deadline], now: Date) -> TutorReply {
        let mine = about.isEmpty ? all : all.filter { d in about.contains { $0.id == d.subjectID } }
        let span = TimeSpan(timeWords, now: now)
        if about.count > 1, !isList, span == nil, !isOverdue {
            return TutorReply(text: about.map { answer(about: [$0], names: names, deadlines: all, now: now).text }.joined(separator: "\n"), sources: [])
        }
        return TutorReply(text: text(about.map(\.name).joined(separator: " und "), mine, names, span, now), sources: [])
    }

    private func text(_ place: String, _ mine: [Deadline], _ names: [Subject], _ span: TimeSpan?, _ now: Date) -> String {
        let schedule = Schedule(), inPlace = place.isEmpty ? "" : "in \(place) ", start = place.isEmpty ? "Gerade" : "In \(place)", nowWord = place.isEmpty ? "" : "gerade "
        func title(_ d: Deadline) -> (kind: String, whose: String) {
            let low = d.title.lowercased(), s = names.first { $0.id == d.subjectID }
            return (low.contains(d.kind.label.lowercased()) ? "" : d.kind.label, s.map { low.contains($0.name.lowercased()) ? "" : " (\($0.name))" } ?? "")
        }
        func line(_ d: Deadline) -> String {
            let t = title(d)
            return "\(t.kind.isEmpty ? "" : t.kind + " ")„\(d.title)“\(t.whose): \(schedule.shortDate(d)), \(schedule.relativeLabel(for: d.due, now: now))."
        }
        func list(_ ds: [Deadline]) -> String {
            let rest = ds.count - 5
            return ds.prefix(5).map { d in
                let t = title(d)
                return "• \(schedule.shortDate(d)): \(t.kind.isEmpty ? "" : t.kind + ": ")\(d.title)\(t.whose)"
            }.joined(separator: "\n") + (rest > 0 ? "\n\nDanach noch \(rest) unter „Termine“." : "")
        }
        func none(_ k: [DeadlineKind]) -> String {
            k.map { [.test, .referat].contains($0) ? "kein \($0.label)" : "keine \($0.label)" }.joined(separator: " und ")
        }

        let undone = mine.filter { !$0.done && (kinds.isEmpty || kinds.contains($0.kind)) }.sorted { $0.due < $1.due }
        let late = undone.filter { schedule.isOverdue($0, now: now) }
        if isOverdue { return late.isEmpty ? "\(start) ist nichts überfällig." : (late.count == 1 ? "Überfällig ist:\n" : "Überfällig sind:\n") + list(late.reversed()) }
        var open = undone.filter { !schedule.isOverdue($0, now: now) }
        let next = mine.filter { !$0.done && !schedule.isOverdue($0, now: now) }.min { $0.due < $1.due }

        // "Klausur zu Analysis": the deadlines that say so. Something no deadline knows is said, not skipped.
        let known = rest.filter { r in open.contains { Self.matches($0, r.word) } }
        if !known.isEmpty {
            open = open.filter { d in known.contains { Self.matches(d, $0.word) } }
        } else if let unknown = rest.first(where: \.isName) {
            let word = unknown.shown.prefix(1).uppercased() + unknown.shown.dropFirst()
            return "Zu „\(word)“ finde ich \(inPlace)keinen Termin." + ((open.first ?? next).map { " Als Nächstes\(place.isEmpty ? " überhaupt" : ""): \(line($0))" } ?? "")
        }

        let lateToo = late.isEmpty ? "" : "\n\nAußerdem überfällig: \(late.count == 1 ? late[0].title : "\(late.count) Termine")."
        if let span {
            let there = open.filter { span.contains($0.due) }
            guard there.isEmpty else { return "\(span.label)\(place.isEmpty ? "" : " \(inPlace.dropLast())"):\n" + list(there) + (span.startsNow && isList ? lateToo : "") }
            let after = open.first { $0.due >= span.end }
            return "\(span.label) steht \(inPlace)\(kinds.isEmpty ? "nichts" : none(kinds)) an." + (after.map { " Danach: \(line($0))" } ?? "") + (span.startsNow && isList ? lateToo : "")
        }
        if isList, open.count > 1 { return "Als Nächstes:\n" + list(open) + lateToo }
        if let first = open.first { return line(first) + (isList ? lateToo : "") }
        if let next { return "\(start) ist \(nowWord)\(none(kinds)) eingetragen. Als Nächstes: \(line(next))" }
        return (place.isEmpty ? "Gerade steht kein Termin an." : "In \(place) steht gerade kein Termin an.") + (isList ? lateToo : "")
    }
}

/// "heute", "bis Freitag", "nächste Woche", "im Januar" as days in the calendar.
struct TimeSpan {
    var start: Date
    var end: Date
    var label: String
    /// Begins today: then what is overdue belongs to the answer.
    var startsNow: Bool

    static let weekdays = ["montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag"]
    static let months = ["januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"]

    func contains(_ d: Date) -> Bool { d >= start && d < end }

    static func isNamed(_ words: [String]) -> Bool { TimeSpan(words, now: Date()) != nil }

    init?(_ words: [String], now: Date) {
        let cal = Schedule.germanCalendar(), today = cal.startOfDay(for: now)
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        let sinceMonday = (cal.component(.weekday, from: today) + 5) % 7
        func pair(_ firsts: [String], _ second: String) -> Bool { zip(words, words.dropFirst()).contains { a, b in b == second && firsts.contains { a.hasPrefix($0) } } }

        var from = 0, to = 0, name = ""
        if words.contains("übermorgen") { (from, to, name) = (2, 3, "übermorgen") }
        else if words.contains("morgen") { (from, to, name) = (1, 2, "morgen") }
        else if words.contains("heute") { (from, to, name) = (0, 1, "heute") }
        else if pair(["diese"], "woche") { (from, to, name) = (0, 7 - sinceMonday, "diese Woche") }
        else if pair(["nächste", "kommende"], "woche") { (from, to, name) = (7 - sinceMonday, 14 - sinceMonday, "nächste Woche") }
        else if words.contains("wochenende") { (from, to, name) = (max(0, 5 - sinceMonday), 7 - sinceMonday, "am Wochenende") }
        else if let d = words.compactMap({ TimeSpan.weekdays.firstIndex(of: $0) }).first {
            from = (d - sinceMonday + 7) % 7
            (to, name) = (from + 1, "am " + TimeSpan.weekdays[d].capitalized)
        } else if let m = words.compactMap({ TimeSpan.months.firstIndex(of: $0) }).first {
            let thisMonth = cal.component(.month, from: today) - 1, year = cal.component(.year, from: today) + (m < thisMonth ? 1 : 0)
            guard let first = cal.date(from: DateComponents(year: year, month: m + 1, day: 1)), let end = cal.date(byAdding: .month, value: 1, to: first) else { return nil }
            (start, self.end, label, startsNow) = (max(first, today), end, "Im " + TimeSpan.months[m].capitalized, m == thisMonth)
            return
        } else { return nil }
        // "bis Freitag", "bis nächste Woche"
        if words.contains("bis"), to > 1 { (from, name) = (0, "bis " + name.replacingOccurrences(of: "am ", with: "")) }
        (start, end, startsNow) = (day(from), day(to), from == 0)
        label = name.prefix(1).uppercased() + name.dropFirst()
    }
}
