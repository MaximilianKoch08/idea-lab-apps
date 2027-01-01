import Foundation

/// Goes through the chosen courses and brings what is new or changed. Each file is reported as soon as it is settled, so
/// an interruption loses nothing.
public struct MoodleSync: Sendable {
    public struct Progress: Equatable, Sendable {
        public var course: String
        public var done: Int
        public var total: Int

        public init(course: String, done: Int, total: Int) { (self.course, self.done, self.total) = (course, done, total) }
    }

    /// What became of a loaded file.
    public enum Kept: Sendable {
        case note(UUID), failed
        /// The student has deleted this file (the note it was): nothing was added.
        case unwanted(UUID)
    }

    let client: MoodleClient
    let now: Date
    /// The automatic round looks for new files and checks known ones once a day; asked for by hand it checks all.
    let isThorough: Bool
    /// Puts a loaded file into the app. The second is what the app had of it so far.
    let keep: @Sendable (MoodleFile, MoodleFile?, URL) async -> Kept
    /// A file is settled.
    let settle: @Sendable (MoodleFile) async -> Void
    let onProgress: @Sendable (Progress) async -> Void

    public init(client: MoodleClient, now: Date, isThorough: Bool, keep: @escaping @Sendable (MoodleFile, MoodleFile?, URL) async -> Kept,
                settle: @escaping @Sendable (MoodleFile) async -> Void, onProgress: @escaping @Sendable (Progress) async -> Void = { _ in }) {
        (self.client, self.now, self.isThorough, self.keep, self.settle, self.onProgress) = (client, now, isThorough, keep, settle, onProgress)
    }

    public struct Result: Equatable, Sendable {
        public var new = 0, changed = 0, failed = 0
        /// Courses that could not be read, by name.
        public var unread: [String] = []
        public init() {}
    }

    public func run(_ courses: [MoodleCourse], known: [MoodleFile]) async throws -> Result {
        var r = Result(), plan: [(MoodleCourse, [MoodleModule])] = []
        var files = Dictionary(known.map { ($0.id, $0) }) { a, _ in a }
        for c in courses {
            await onProgress(Progress(course: c.name, done: 0, total: 0))
            do { plan.append((c, try await client.modules(of: c.id))) } catch MoodleProblem.changed { r.unread.append(c.name) }
        }
        let total = plan.reduce(0) { $0 + $1.1.count + 1 }
        var done = 0
        for (c, modules) in plan {
            for m in modules {
                await onProgress(Progress(course: c.name, done: done, total: total))
                try Task.checkCancellation()
                done += 1
                // A single file that was seen lately needs no look at its page. Every look counts as a visit in Moodle.
                if m.kind == "resource", let old = files["m\(m.id)"], old.state != .failed {
                    if let f = try await recheck(old, title: m.title, &r) { files[f.id] = f; continue }
                }
                for (offer, answer) in try await client.offers(m) {
                    try Task.checkCancellation()
                    let f = try await take(offer, answer, course: c.id, old: files[offer.id], &r)
                    files[f.id] = f
                }
            }
            await onProgress(Progress(course: c.name, done: done, total: total))
            done += 1
            for offer in try await client.loose(in: c.id) {
                let f = try await take(offer, nil, course: c.id, old: files[offer.id], &r)
                files[f.id] = f
            }
        }
        return r
    }

    private func isDue(_ f: MoodleFile) -> Bool { isThorough || now.timeIntervalSince(f.checked) > 20 * 3600 || f.checked > now }

    /// nil: its address no longer works, so the page has to be asked again.
    private func recheck(_ old: MoodleFile, title: String, _ r: inout Result) async throws -> MoodleFile? {
        guard isDue(old) else { return old }
        guard let u = URL(string: old.url), let answer = try await client.describe(u) else { return nil }
        return try await take(MoodleOffer(id: old.id, name: old.name, title: title, url: u), answer, course: old.course, old: old, &r)
    }

    private func take(_ o: MoodleOffer, _ answer: MoodleResponse?, course: Int, old: MoodleFile?, _ r: inout Result) async throws -> MoodleFile {
        if let old, old.state != .failed, answer == nil, !isDue(old) { return old }
        var f = MoodleFile(id: o.id, course: course, name: o.name, title: o.title, url: o.url.absoluteString, state: .taken, tag: old?.tag, size: old?.size ?? 0, checked: now, note: old?.note)
        guard MoodleKind.isTaken(o.name) else {
            (f.state, f.size) = (.otherKind, answer?.size ?? f.size)
            await settle(f)
            return f
        }
        var seen = answer
        if seen == nil { seen = try await client.describe(o.url) }
        guard let seen else { return await fail(f, old, &r) }
        // Without a fingerprint the size has to do.
        if let old, old.state == .taken, seen.tag == nil ? seen.size == 0 || seen.size == old.size : seen.tag == old.tag {
            f.size = seen.size
            await settle(f)
            return f
        }
        (f.tag, f.size) = (seen.tag, seen.size)
        guard f.size <= MoodleKind.maxSize else {
            f.state = .tooBig
            await settle(f)
            return f
        }
        guard let loaded = try await client.load(o.url), let file = loaded.file else { return await fail(f, old, &r) }
        defer { try? FileManager.default.removeItem(at: file) }
        switch await keep(f, old, file) {
        case .failed: return await fail(f, old, &r)
        case let .unwanted(id): f.note = id
        case let .note(id):
            f.note = id
            if old?.state == .taken { r.changed += 1 } else { r.new += 1 }
        }
        await settle(f)
        return f
    }

    /// What the app already has stays as it is.
    private func fail(_ f: MoodleFile, _ old: MoodleFile?, _ r: inout Result) async -> MoodleFile {
        r.failed += 1
        if let old, old.state == .taken { return old }
        var f = f
        (f.state, f.tag) = (.failed, nil)
        await settle(f)
        return f
    }
}

// MARK: Which course is which subject

public enum CourseMatcher {
    /// By name. Courses that could be several subjects, or none, stay open.
    public static func subject(for course: MoodleCourse, in subjects: [Subject]) -> Subject? {
        let e = CalendarEvent(uid: nil, summary: course.name, description: "", categories: [course.short], start: Date(timeIntervalSince1970: 0), allDay: true)
        if let s = CalendarImporter().match(e, subjects: subjects) { return s }
        // "Elektro Technik" is "Grundlagen der Elektrotechnik", "Informatik" is "Ingenieurinformatik".
        let words = CalendarImporter.tokens(course.name)
        var best: (subject: Subject, length: Int)?, isTie = false
        for s in subjects {
            for name in [s.name] + s.aliases {
                let mine = CalendarImporter.tokens(name).filter { !$0.allSatisfy(\.isNumber) }.joined()
                guard mine.count >= 6, words.contains(where: { $0.hasSuffix(mine) }) || zip(words, words.dropFirst()).contains(where: { $0 + $1 == mine }) else { continue }
                if best == nil || mine.count > best!.length { (best, isTie) = ((s, mine.count), false) } else if mine.count == best!.length, best!.subject.id != s.id { isTie = true }
            }
        }
        return isTie ? nil : best?.subject
    }

    public static let instructions = """
    Du ordnest die Kurse aus dem Moodle einer Schülerin oder eines Studenten ihren Fächern zu. Ein Kurs gehört zu einem Fach, wenn er dessen Stoff behandelt, auch wenn er anders heißt oder englisch ist \
    (Computer Aided Design gehört zu CAX, Experimentalphysik zu Physik). Infos, Fachschaften, Sprachkurse und alles, was zu keinem Fach passt, bekommen 0. Im Zweifel 0.
    """

    public static func prompt(_ courses: [MoodleCourse], _ subjects: [Subject]) -> String {
        "Fächer:\n" + subjects.enumerated().map { "\($0 + 1). \($1.name)" }.joined(separator: "\n")
            + "\n\nKurse:\n" + courses.enumerated().map { "\($0 + 1). \($1.name.prefix(120))" }.joined(separator: "\n")
    }

    /// Lines like "3=1": course 3 is subject 1. Anything else is ignored.
    public static func read(_ answer: String, _ courses: [MoodleCourse], _ subjects: [Subject]) -> [Int: UUID] {
        var out: [Int: UUID] = [:]
        for m in answer.matches(of: #/(?m)^\s*(\d{1,3})\s*=\s*(\d{1,3})\s*$/#) {
            guard let c = Int(m.1), let s = Int(m.2), courses.indices.contains(c - 1), subjects.indices.contains(s - 1) else { continue }
            out[courses[c - 1].id] = subjects[s - 1].id
        }
        return out
    }

    /// Asks the strong model. It gets names only.
    public static func ask(_ model: CloudModel, key: String, transport: any CloudTransport, courses: [MoodleCourse], subjects: [Subject]) async -> (found: [Int: UUID], dollars: Double) {
        guard !courses.isEmpty, !subjects.isEmpty else { return ([:], 0) }
        var talk = CloudConversation(model: model, key: key, transport: transport, system: instructions + "\nAntworte nur mit einer Zeile je Kurs in der Form Kursnummer=Fachnummer, zum Beispiel 3=1.",
                                     question: prompt(courses, subjects))
        (talk.maxTokens, talk.effort) = (4000, "low")
        let text = (try? await talk.next())?.text ?? ""
        return (read(text, courses, subjects), talk.dollars)
    }
}

// MARK: In the app's data

extension AppData {
    /// Takes the list of courses as Moodle has it now. What the student chose stays; new ones get a suggestion by name.
    public mutating func takeCourses(_ fresh: [MoodleCourse], now: Date) {
        guard var link = moodle else { return }
        link.courses = fresh.map { c in
            var c = c
            if c.isOver(now) { c.isRunning = false }
            if let old = link.course(c.id) { (c.subjectID, c.hint) = (old.subjectID, old.hint) }
            // After the start nothing is taken without being asked for: a new course waits for the student.
            else if c.isRunning, !link.isSetUp, let s = CourseMatcher.subject(for: c, in: subjects) { (c.subjectID, c.hint) = (s.id, .name) }
            return c
        }
        moodle = link
    }

    /// Where a course belongs, chosen by the student or suggested. Its files and open dates move along, unless the
    /// student has put them elsewhere.
    public mutating func assignCourse(_ id: Int, to subject: UUID?, hint: MoodleCourse.Hint? = nil) {
        guard let i = moodle?.courses.firstIndex(where: { $0.id == id }), var c = moodle?.courses[i] else { return }
        let old = c.subjectID
        (c.subjectID, c.hint) = (subject, hint)
        moodle!.courses[i] = c
        guard let subject, subject != old else { return }
        let mine = Set(moodle!.files.filter { $0.course == id }.compactMap(\.note))
        for k in notes.indices where old != nil && mine.contains(notes[k].id) && notes[k].subjectID == old { notes[k].subjectID = subject }
        for k in deadlines.indices where deadlines[k].source == .calendar && deadlines[k].course == c.short && !c.short.isEmpty && deadlines[k].subjectID == old { deadlines[k].subjectID = subject }
    }

    /// Dates from the calendar link carry the short name of their course: those without a subject get the course's.
    public mutating func matchMoodleDates() {
        let of = Dictionary((moodle?.courses ?? []).compactMap { c in c.subjectID.map { (c.short, $0) } }) { a, _ in a }
        for k in deadlines.indices where deadlines[k].source == .calendar && deadlines[k].subjectID == nil {
            if let c = deadlines[k].course, let s = of[c] { deadlines[k].subjectID = s }
        }
    }

    public mutating func settle(_ f: MoodleFile) {
        guard moodle != nil else { return }
        if let i = moodle!.files.firstIndex(where: { $0.id == f.id }) { moodle!.files[i] = f } else { moodle!.files.append(f) }
    }
}
