import Foundation

/// The strong model as tutor (what goes along at once: Max, 2 Jan). Over all subjects only the names of the files, by subject; in a
/// subject also the text of the files changed last; beside an open file all of that file, and the page on the screen as a picture.
/// Everything else it searches and opens itself, whole files too, as often as it needs. Every place it names is checked
/// against what it was shown. What the app says to it is in `Prompts`.
public struct CloudTutor: SubjectTutor {
    public var model: CloudModel
    public var key: String
    public var transport: any CloudTransport
    /// A picture of a page, counted from 1. nil: there is none.
    public var picture: @Sendable (UUID, Int) async -> PageImage?
    /// The conversation so far, oldest first.
    public var history: [ChatMessage]
    /// No file is locked or left out: then answers without a source can go along too.
    public var isEverythingAllowed: Bool
    /// Whose a file is, for the chat over all subjects.
    public var subjects: [Subject]
    /// The file the question is asked beside.
    public var open: OpenFile?
    /// The lessons of the next days, one line each.
    public var timetable: [String] = []
    public var onStep: @Sendable (String) -> Void
    public var onCost: @Sendable (Double) -> Void

    /// Not there to save: they end a loop, and keep within what the models take at once (a million tokens).
    public static let rounds = 12, callsPerRound = 12, picturesPerCall = 10
    /// Mistral takes only a few in one request.
    static func pictures(_ m: CloudModel) -> Int { m == .claude ? 30 : 7 }
    /// Letters of an open file, and as many again that it may open: about 200,000 tokens each.
    public static let mostText = 600_000
    /// All of the conversation before.
    public static let mostHistory = 200_000
    /// After opening this much, in dollars, it has to answer with what it has. What goes along at once does not count.
    public static let mostPerQuestion = 0.50
    /// The files changed last, in the chat of a subject.
    public static let latestFiles = 5, latestText = 40_000
    public static let turnsBack = 40

    public init(model: CloudModel, key: String, transport: any CloudTransport, history: [ChatMessage] = [], isEverythingAllowed: Bool = true, subjects: [Subject] = [],
                open: OpenFile? = nil, timetable: [String] = [], picture: @escaping @Sendable (UUID, Int) async -> PageImage? = { _, _ in nil }, onStep: @escaping @Sendable (String) -> Void = { _ in },
                onCost: @escaping @Sendable (Double) -> Void = { _ in }) {
        self.model = model
        self.key = key
        self.transport = transport
        self.history = history
        self.isEverythingAllowed = isEverythingAllowed
        self.subjects = subjects
        self.open = open
        self.timetable = timetable
        self.picture = picture
        self.onStep = onStep
        self.onCost = onCost
    }

    public func reply(to question: String, subject: Subject, notes: [Note], deadlines: [Deadline], now: Date) async -> TutorReply {
        let dates = DateQuestion(question, after: FollowUp.context(for: question, in: history, now: now), subjects: subject.isEverything ? subjects : [subject])
        do {
            return try await ask(question, subject, notes, deadlines, now)
        } catch {
            if Task.isCancelled { return TutorReply(text: "", sources: []) }
            let problem = error as? CloudProblem ?? .other("\(error)")
            var r = dates.isAsked ? dates.answer(about: subject.isEverything ? [] : [subject], names: subjects, deadlines: deadlines, now: now)
                : await OpenFile.reply(to: question, open: open, tutor: NotesSearchTutor(), subject: subject, notes: notes, now: now)
            r.refs = r.sources.isEmpty ? [] : r.refs
            r.text = "\(model.name) konnte nicht antworten. \(problem.text)\n\nDie Suche ohne KI: \(r.text)"
            return r
        }
    }

    private func ask(_ question: String, _ subject: Subject, _ notes: [Note], _ deadlines: [Deadline], _ now: Date) async throws -> TutorReply {
        let shelf = Shelf(notes: notes, subjects: subject.isEverything ? subjects : [], first: open?.note)
        let along = open.flatMap { Self.beside($0, shelf) } ?? (subject.isEverything ? nil : Self.latest(shelf))
        // The page on the screen belongs to the question: turning pages must not change what comes before it.
        var intro = "", onScreen: [PageImage] = [], shownPage: Page?
        if let open, let key = shelf.key(of: open.note), let note = shelf.note(key) {
            let count = shelf.inParts.contains(note.id) ? 1 : max(note.pageCount ?? 1, 1), page = count > 1 ? open.page.map { min(max($0, 1), count) } : 1
            if let page, let image = await picture(note.id, page) { (onScreen, shownPage) = ([image], Page(note: note.id, page: page)) }
            if let page, count > 1 || !onScreen.isEmpty { intro = Prompts.pageOnScreen("\(key) S. \(page)", hasPicture: !onScreen.isEmpty) }
        }
        var talk = CloudConversation(model: model, key: key, transport: transport, system: Self.instructions(subject, shelf, deadlines, subjects, now, contents: along?.text, timetable: timetable, isEverythingAllowed: isEverythingAllowed),
                                     tools: notes.isEmpty ? [] : Prompts.tools, history: Self.turns(history, allowed: Set(notes.map(\.id)), isEverythingAllowed: isEverythingAllowed),
                                     question: intro + question, images: onScreen)
        var seen = Seen(), picturesLeft = Self.pictures(model), text = "", atOnce = 0.0
        if let along {
            for (page, words) in along.pages { seen.add(page, words) }
        }
        if let shownPage { seen.add(shownPage, 0, byPicture: true) }
        defer { onCost(talk.dollars) }
        var isLast = false
        for round in 1...Self.rounds {
            let turn = try await talk.next()
            try Task.checkCancellation()
            if round == 1 { atOnce = talk.dollars }
            guard !turn.calls.isEmpty else {
                guard !turn.isCut || turn.text.count > 200 else { throw CloudProblem.tooLong }
                text = turn.text + (turn.isCut ? "\n\n(Die Antwort war zu lang und ist hier abgeschnitten.)" : "")
                break
            }
            guard round < Self.rounds, !isLast else { throw CloudProblem.tooMuch }
            isLast = round == Self.rounds - 1 || talk.dollars - atOnce > Self.mostPerQuestion
            var results: [CloudConversation.Result] = []
            for (i, call) in turn.calls.enumerated() {
                var r = i < Self.callsPerRound ? await run(call, shelf, &seen, &picturesLeft) : .init(call: call, text: Prompts.tooManyCalls, images: [])
                if isLast { r.text += Prompts.answerNow }
                results.append(r)
            }
            talk.answer(results)
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CloudProblem.other("leere Antwort") }
        // What it was to see only as a picture, and the service took none.
        if talk.lostPictures > 0 { seen.forgetPictures(except: talk.lostPictures == 1 ? shownPage : nil) }
        let (answer, refs) = Self.numbered(Self.tidy(text), shelf: shelf, seen: seen)
        let sources = refs.enumerated().map { i, r in "[\(i + 1)] " + shelf.title(of: r) }
        let read = seen.pages.isEmpty ? nil : ReadReport(files: Set(seen.pages.map(\.note)).count, allFiles: notes.count, words: seen.words,
                                                        allWords: notes.reduce(0) { $0 + ReadReport.words($1.body) })
        var reply = TutorReply(text: answer, sources: sources, origin: .cloud, read: read, refs: refs, model: model.name)
        reply.seen = Set(seen.pages.map(\.note)).sorted { $0.uuidString < $1.uuidString }
        return reply
    }

    // MARK: What the model may do

    /// The text, and the words on each of its pages.
    typealias Along = (text: String, pages: [Page: Int])

    /// A file's text, page by page, under its short name. `only`: these pages.
    private static func text(_ note: Note, _ key: String, only: [Int]? = nil) -> Along {
        let texts = Dictionary(FileSearch.pages(of: note).map { ($0.page, $0.lines.joined(separator: "\n")) }, uniquingKeysWith: { a, _ in a }), all = only ?? Array(1...max(note.pageCount ?? 1, 1))
        var out: [String] = [], pages: [Page: Int] = [:]
        for p in all {
            let text = texts[p] ?? ""
            // A page without readable text was not seen yet.
            if !text.isEmpty { pages[Page(note: note.id, page: p)] = ReadReport.words(text) }
            out.append("[\(key) S. \(p)]\n" + (text.isEmpty ? Prompts.noText : text))
        }
        return (out.joined(separator: "\n\n"), pages)
    }

    /// The open file, all of it. Only a file longer than `mostText` loses its pages farthest from the one on the screen.
    static func beside(_ open: OpenFile, _ shelf: Shelf, most: Int = mostText) -> Along? {
        guard let key = shelf.key(of: open.note), let note = shelf.note(key) else { return nil }
        let count = max(note.pageCount ?? 1, 1), page = min(max(open.page ?? 1, 1), count)
        var sizes = [Int: Int]()
        for (p, lines) in FileSearch.pages(of: note) { sizes[p] = lines.reduce(0) { $0 + $1.count + 1 } }
        var left = most, taken: [Int] = []
        for p in (1...count).sorted(by: { (abs($0 - page), $0) < (abs($1 - page), $1) }) {
            guard sizes[p, default: 0] <= left else { break }
            left -= sizes[p, default: 0]
            taken.append(p)
        }
        taken.sort()
        let t = text(note, key, only: taken), missing = (1...count).filter { !taken.contains($0) }
        return (Prompts.openFile(key, isAlone: open.isAlone, missing: missing.isEmpty ? nil : ranges(missing), text: t.text), t.pages)
    }

    /// In the chat of a subject: the files changed last, whole ones, as long as they fit.
    static func latest(_ shelf: Shelf) -> Along? {
        var left = latestText, parts: [String] = [], pages: [Page: Int] = [:]
        for n in shelf.notes where parts.count < latestFiles {
            guard !n.body.isEmpty, n.body.count <= left, let key = shelf.key(of: n.id) else { continue }
            let t = text(n, key)
            left -= n.body.count
            parts.append(t.text)
            pages.merge(t.pages) { a, _ in a }
        }
        return parts.isEmpty ? nil : (Prompts.latestFiles(parts.joined(separator: "\n\n")), pages)
    }

    /// "S. 1–40 und S. 300"
    static func ranges(_ pages: [Int]) -> String {
        var out: [(Int, Int)] = []
        for p in pages.sorted() { if let last = out.last, last.1 == p - 1 { out[out.count - 1].1 = p } else { out.append((p, p)) } }
        return out.map { $0.0 == $0.1 ? "S. \($0.0)" : "S. \($0.0)–\($0.1)" }.joined(separator: " und ")
    }

    static func instructions(_ subject: Subject, _ shelf: Shelf, _ deadlines: [Deadline], _ subjects: [Subject], _ now: Date, contents: String? = nil, timetable: [String] = [], isEverythingAllowed: Bool = true) -> String {
        let schedule = Schedule(), day = Date.FormatStyle(date: .complete, time: .omitted, locale: Locale(identifier: "de_DE"), timeZone: Schedule.germanCalendar().timeZone)
        let open = deadlines.filter { !$0.done }.sorted { $0.due < $1.due }.prefix(100).map { d in
            Prompts.deadline(schedule.shortDate(d), when: schedule.isOverdue(d, now: now) ? Prompts.overdue : schedule.relativeLabel(for: d.due, now: now), kind: d.kind.label,
                             title: GroundedPrompt.oneLine(d.title, max: 100), subject: subject.isEverything ? subjects.first { $0.id == d.subjectID }?.name : nil)
        }
        return Prompts.chat(place: subject.isEverything ? nil : GroundedPrompt.oneLine(subject.name, max: 60), today: now.formatted(day), files: shelf.list(isAll: isEverythingAllowed), deadlines: open,
                            timetable: timetable, contents: contents)
    }

    /// The last few turns, starting with a question and taking turns, as both services want it.
    /// An answer from a file that is locked by now stays here.
    static func turns(_ history: [ChatMessage], allowed: Set<UUID>, isEverythingAllowed: Bool = true) -> [(isStudent: Bool, text: String)] {
        var out: [(isStudent: Bool, text: String)] = []
        for m in history.suffix(turnsBack) {
            let from = (m.refs ?? []).map(\.note) + (m.seen ?? [])
            if m.role == .tutor, !from.allSatisfy(allowed.contains) || from.isEmpty && m.read != nil && !isEverythingAllowed {
                if out.last?.isStudent == true { out.removeLast() }
                continue
            }
            let isStudent = m.role == .student
            if out.isEmpty, !isStudent { continue }
            if out.last?.isStudent == isStudent { out.removeLast() }
            // Its numbers belong to that answer: the model would copy them.
            out.append((isStudent, String(m.text.replacing(#/\s\[\d+\](?:\[\d+\])*/#, with: "").prefix(20_000))))
        }
        if out.last?.isStudent == true { out.removeLast() }
        // A question and its answer go together.
        while out.count > 1, out.reduce(0, { $0 + $1.text.count }) > mostHistory { out.removeFirst(2) }
        return out
    }

    struct Page: Hashable { var note: UUID; var page: Int }
    /// What the model had before it: only that can be a source.
    struct Seen {
        /// The words on each page. Asked for again they don't count twice.
        private var found: [Page: Int] = [:]
        private var byPicture: Set<Page> = []
        /// Letters it has opened itself.
        var letters = 0
        var pages: Set<Page> { Set(found.keys) }
        var words: Int { found.values.reduce(0, +) }

        mutating func add(_ p: Page, _ words: Int, byPicture: Bool = false) {
            if byPicture, found[p] == nil { self.byPicture.insert(p) } else if !byPicture { self.byPicture.remove(p) }
            found[p] = max(found[p] ?? 0, words)
        }
        mutating func forgetPictures(except kept: Page?) {
            for p in byPicture where p != kept { found[p] = nil }
        }
    }

    private func run(_ call: CloudConversation.Call, _ shelf: Shelf, _ seen: inout Seen, _ picturesLeft: inout Int) async -> CloudConversation.Result {
        switch call.name {
        case "suchen":
            let words = (call.input["woerter"].array.compactMap(\.string) + [call.input["woerter"].string].compactMap { $0 }).prefix(10)
            onStep("Sucht: " + words.joined(separator: ", "))
            var lines: [String] = [], known = Set<String>()
            for w in words {
                for h in FileSearch.hits(w, in: shelf.notes, perFile: 10, limit: 40) {
                    guard let d = shelf.key(of: h.noteID), known.insert(h.id).inserted else { continue }
                    let page = h.page ?? 1
                    if !h.snippet.isEmpty, !h.isSimilar { seen.add(Page(note: h.noteID, page: page), ReadReport.words(h.snippet)) }
                    lines.append("[\(d) S. \(page)] \(h.snippet.isEmpty ? Prompts.nameFits : h.snippet)" + (h.isSimilar ? Prompts.onlySimilar : "") + (h.more > 0 ? Prompts.morePages(h.more) : ""))
                }
            }
            return .init(call: call, text: lines.isEmpty ? Prompts.nothingFound : lines.prefix(120).joined(separator: "\n"), images: [])
        case "datei_lesen":
            guard let note = shelf.note(call.input["datei"].string ?? "") else { return .init(call: call, text: Prompts.noSuchFile, images: []) }
            let texts = FileSearch.pages(of: note), count = max(note.pageCount ?? 1, 1), key = shelf.key(of: note.id) ?? ""
            let asked = call.input["seiten"].array.compactMap(\.int) + [call.input["seiten"].int].compactMap { $0 }
            var wanted: [Int] = []
            for p in asked where (1...count).contains(p) && !wanted.contains(p) { wanted.append(p) }
            guard asked.isEmpty || !wanted.isEmpty else { return .init(call: call, text: Prompts.noSuchPages(count), images: []) }
            onStep("Liest \(note.title.isEmpty ? "Ohne Titel" : note.title)" + (count > 1 && !wanted.isEmpty && !shelf.inParts.contains(note.id) ? ", " + Self.ranges(wanted) : ""))
            var out: [String] = [], images: [PageImage] = []
            for p in wanted.isEmpty ? Array(1...count) : wanted {
                let text = texts.first { $0.page == p }?.lines.joined(separator: "\n") ?? ""
                guard seen.letters + text.count <= Self.mostText else { out.append(Prompts.rest(p)); break }
                seen.letters += text.count
                var mark = ""
                if call.input["bild"].bool == true || text.isEmpty {
                    if images.count < Self.picturesPerCall, picturesLeft > 0, let image = await picture(note.id, p) {
                        images.append(image)
                        picturesLeft -= 1
                        mark = Prompts.picture(images.count)
                    } else { mark = Prompts.noPicture }
                }
                // Neither its words nor a picture: it was not seen.
                if !text.isEmpty { seen.add(Page(note: note.id, page: p), ReadReport.words(text)) } else if mark != Prompts.noPicture { seen.add(Page(note: note.id, page: p), 0, byPicture: true) }
                out.append("[\(key) S. \(p)]\(mark)\n" + (text.isEmpty ? Prompts.noText : text))
            }
            return .init(call: call, text: out.joined(separator: "\n\n"), images: images)
        default: return .init(call: call, text: Prompts.noSuchTool, images: [])
        }
    }

    /// The files under short names, the last used first.
    struct Shelf {
        let notes: [Note]
        let subjects: [Subject]
        /// Files without pages of their own, cut into parts so that all of a long one can be read.
        private(set) var inParts: Set<UUID> = []

        /// `first`: the open file, so that it is always there.
        init(notes: [Note], subjects: [Subject], first: UUID? = nil) {
            var parts: Set<UUID> = []
            self.notes = notes.sorted { ($0.id == first ? 1 : 0, $0.lastTouched) > ($1.id == first ? 1 : 0, $1.lastTouched) }.prefix(1000).map { n in
                guard n.notebook == nil, (n.pageStarts?.count ?? 0) < 2 else { return n }
                parts.insert(n.id)
                return Shelf.cut(n)
            }
            self.subjects = subjects
            inParts = parts
        }

        /// Parts of about 5000 letters, ending where a line ends.
        static func cut(_ n: Note, _ most: Int = 5000) -> Note {
            var n = n
            (n.pageStarts, n.pageCount) = (nil, 1)
            guard n.body.count > most else { return n }
            var lines: [String] = [], starts = [0], size = 0
            for line in n.body.components(separatedBy: "\n") {
                var rest = Substring(line)
                repeat {
                    let piece = rest.prefix(most)
                    rest = rest.dropFirst(piece.count)
                    if size > 0, size + piece.count > most { starts.append(lines.count); size = 0 }
                    lines.append(String(piece))
                    size += piece.count + 1
                } while !rest.isEmpty
            }
            (n.body, n.pageStarts, n.pageCount) = (lines.joined(separator: "\n"), starts, starts.count)
            return n
        }

        func key(of id: UUID) -> String? { notes.firstIndex { $0.id == id }.map { "D\($0 + 1)" } }
        func note(_ key: String) -> Note? {
            guard let n = Int(key.drop { !$0.isNumber }.prefix(while: \.isNumber)), notes.indices.contains(n - 1) else { return nil }
            return notes[n - 1]
        }
        /// Over all subjects it is sorted by them, and a subject without files is there too. `isAll`: none is locked.
        func list(isAll: Bool = true) -> String {
            guard !subjects.isEmpty else { return notes.indices.map(line).joined(separator: "\n") }
            let known = Set(subjects.map(\.id)), rest = notes.indices.filter { !known.contains(notes[$0].subjectID) }
            return (subjects.map { s in (GroundedPrompt.oneLine(s.name, max: 60), notes.indices.filter { notes[$0].subjectID == s.id }) } + (rest.isEmpty ? [] : [(Prompts.noSubject, rest)]))
                .map { name, mine in "\(name):\n" + (mine.isEmpty ? (isAll ? Prompts.noFiles : Prompts.noneAllowed) : mine.map(line).joined(separator: "\n")) }.joined(separator: "\n")
        }
        private func line(_ i: Int) -> String {
            let n = notes[i]
            return Prompts.file("D\(i + 1)", GroundedPrompt.oneLine(GroundedPrompt.sanitize(n.title.isEmpty ? Prompts.noTitle : n.title), max: 80), kind: Prompts.kinds[n.kind.rawValue], pages: n.pageCount ?? 1, isParts: inParts.contains(n.id))
        }
        func title(of r: SourceRef) -> String {
            guard let n = notes.first(where: { $0.id == r.note }) else { return "" }
            return (n.title.isEmpty ? "Ohne Titel" : n.title) + (r.page.map { ", S. \($0)" } ?? "")
        }
    }

    /// "[D2 S. 4]" becomes "[1]". A place the model was never shown loses its mark: it can't be a source.
    static func numbered(_ text: String, shelf: Shelf, seen: Seen) -> (String, [SourceRef]) {
        var refs: [SourceRef] = [], out = ""
        // A bare number is nothing it could know.
        let cleaned = text.replacing(#/\s\[\d+\](?:\[\d+\])*(?=[\s.,;:)]|$)/#, with: "")
        var rest = Substring(cleaned)
        while let open = rest.firstIndex(of: "["), let close = rest[open...].firstIndex(of: "]") {
            let inside = rest[rest.index(after: open)..<close]
            let places = inside.contains("\n") ? [] : inside.matches(of: #/D(\d+)(?:[,:]?\s*(?:S\.|Seiten?)\s*(\d+)(?:\s*[–-]\s*(\d+))?)?/#)
            guard !places.isEmpty else {
                out += rest[...open]
                rest = rest[rest.index(after: open)...]
                continue
            }
            out += rest[..<open]
            var numbers: [Int] = []
            for p in places {
                guard let n = shelf.note("D" + p.1) else { continue }
                let from = p.2.flatMap { Int($0) } ?? 1, to = min(p.3.flatMap { Int($0) } ?? from, from + 5)
                for page in from...max(from, to) where seen.pages.contains(Page(note: n.id, page: page)) {
                    let ref = SourceRef(note: n.id, page: (n.pageCount ?? 1) > 1 && !shelf.inParts.contains(n.id) ? page : nil)
                    if !refs.contains(ref) { refs.append(ref) }
                    let number = refs.firstIndex(of: ref)! + 1
                    if !numbers.contains(number) { numbers.append(number) }
                }
            }
            if numbers.isEmpty { while out.last == " " { out.removeLast() } } else { out += numbers.map { "[\($0)]" }.joined() }
            rest = rest[rest.index(after: close)...]
        }
        return (out + rest, refs)
    }

    /// What slips through although it was asked not to: headings, dashes as list signs.
    static func tidy(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").map { line in
            let t = line.drop { $0 == " " }, indent = line.prefix(line.count - t.count)
            if t.hasPrefix("#") { return "**" + t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "") + "**" }
            if t.hasPrefix("- ") || t.hasPrefix("* ") { return indent + "• " + t.dropFirst(2) }
            return line
        }.joined(separator: "\n")
    }
}

/// Reads a page of handwriting, much better than the system can before iPadOS 27.
public enum CloudReader {
    /// Throws rather than giving back something that is not on the page. `onCost` comes in every case.
    public static func read(_ page: PageImage, model: CloudModel, key: String, transport: any CloudTransport, onCost: (Double) -> Void) async throws -> String {
        var talk = CloudConversation(model: model, key: key, transport: transport, system: Prompts.handwriting, question: Prompts.handwritingQuestion, images: [page])
        talk.effort = "low"
        talk.needsPictures = true
        defer { onCost(talk.dollars) }
        let turn = try await talk.next(), text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !turn.isCut, !text.isEmpty else { throw CloudProblem.tooLong }
        return text == "LEER" ? "" : text
    }

    /// One cheap question, to see whether the key works.
    public static func check(model: CloudModel, key: String, transport: any CloudTransport) async -> CloudProblem? {
        var talk = CloudConversation(model: model, key: key, transport: transport, system: Prompts.check, question: Prompts.checkQuestion)
        talk.maxTokens = 1000
        talk.effort = "low"
        do { _ = try await talk.next(); return nil } catch { return error as? CloudProblem ?? .other("\(error)") }
    }
}
