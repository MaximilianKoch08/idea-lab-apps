import Foundation

// MARK: What the app keeps

/// The student's Moodle: which course belongs to which subject, and which files were taken from it. No password and no
/// login in here: the login is in this device's keychain.
public struct MoodleLink: Codable, Equatable, Sendable {
    /// "https://www.moodle.tum.de"
    public var root: String
    public var courses: [MoodleCourse]
    public var files: [MoodleFile]
    public var lastSync: Date?
    /// Moodle ended the login: nothing comes until the student logs in again.
    public var needsLogin: Bool
    /// The student looked over the courses and said yes. Before that nothing is loaded.
    public var isSetUp: Bool
    /// The calendar link for dates is fetched once: one the student took out again stays out.
    public var hasAskedForDates = false
    /// A round was cut off (screen locked, no connection): it goes on as soon as the app is back.
    public var unfinished: Round?
    /// Subjects of courses Moodle no longer lists, in case they come back.
    public var remembered: [Int: UUID] = [:]

    /// Started by the student, or by the app itself: then only in Wi-Fi.
    public enum Round: String, Codable, Sendable { case byHand, quiet }

    public init(root: String, courses: [MoodleCourse] = [], files: [MoodleFile] = [], lastSync: Date? = nil, needsLogin: Bool = false, isSetUp: Bool = false) {
        (self.root, self.courses, self.files, self.lastSync, self.needsLogin, self.isSetUp) = (root, courses, files, lastSync, needsLogin, isSetUp)
    }

    enum CodingKeys: String, CodingKey { case root, courses, files, lastSync, needsLogin, isSetUp, hasAskedForDates, unfinished, remembered }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        root = try c.decode(String.self, forKey: .root)
        courses = (try c.decodeIfPresent([Lossy<MoodleCourse>].self, forKey: .courses) ?? []).compactMap(\.value)
        files = (try c.decodeIfPresent([Lossy<MoodleFile>].self, forKey: .files) ?? []).compactMap(\.value)
        lastSync = try? c.decodeIfPresent(Date.self, forKey: .lastSync)
        needsLogin = (try? c.decodeIfPresent(Bool.self, forKey: .needsLogin)) ?? false
        isSetUp = (try? c.decodeIfPresent(Bool.self, forKey: .isSetUp)) ?? false
        hasAskedForDates = (try? c.decodeIfPresent(Bool.self, forKey: .hasAskedForDates)) ?? false
        unfinished = try? c.decodeIfPresent(Round.self, forKey: .unfinished)
        remembered = (try? c.decodeIfPresent([Int: UUID].self, forKey: .remembered)) ?? [:]
    }

    public var host: String { URL(string: root)?.host ?? root }
    public func course(_ id: Int) -> MoodleCourse? { courses.first { $0.id == id } }
    /// Courses whose files are taken.
    public var loaded: [MoodleCourse] { courses.filter { $0.subjectID != nil } }
    /// Turned up after the start, and the student has not looked at them yet.
    public var new: [MoodleCourse] { courses.filter { $0.isNew == true && $0.subjectID == nil } }
}

public struct MoodleCourse: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    /// What the calendar calls it ("MA9411 W26").
    public var short: String
    /// Of this semester. Older ones are listed apart.
    public var isRunning: Bool
    /// Where its files go. nil: they are not taken.
    public var subjectID: UUID?
    /// How `subjectID` was found, until the student has looked at it.
    public var hint: Hint?
    /// Turned up after the start: nothing is loaded before the student says so, but this subject would fit.
    public var isNew: Bool?
    public var suggested: UUID?
    /// Where its files went before the student chose "Nicht laden".
    public var lastSubject: UUID?

    public enum Hint: String, Codable, Sendable { case name, model }

    public init(id: Int, name: String, short: String = "", isRunning: Bool = true, subjectID: UUID? = nil, hint: Hint? = nil) {
        (self.id, self.name, self.short, self.isRunning, self.subjectID, self.hint) = (id, name, short, isRunning, subjectID, hint)
    }

    /// Many courses have no end in Moodle, but their semester in the name: "WiSe 2025/26" is over in April 2026.
    func isOver(_ now: Date, calendar: Calendar = Schedule.germanCalendar()) -> Bool {
        var end: Date?
        for m in (name + " " + short).matches(of: #/(?i)\b(WiSe|WS|W|Wintersemester|SoSe|SS|S|Sommersemester)\s?(20)?(\d{2})(?:\s?\/\s?(?:20)?(\d{2}))?\b/#) {
            guard let y = Int(m.3) else { continue }
            let isWinter = m.1.lowercased().hasPrefix("w")
            // "W26" and "S26" alone could be anything: a year has to be near.
            guard let d = calendar.date(from: DateComponents(year: 2000 + y + (isWinter ? 1 : 0), month: isWinter ? 4 : 10, day: 1)), abs(d.timeIntervalSince(now)) < 12 * 366 * 86_400 else { continue }
            end = max(end ?? d, d)
        }
        return end.map { $0 <= now } ?? false
    }

    /// "Mathematik 1 (MSE) [MA9411] (WiSe 2026/27)" → "Mathematik 1": the name of a new subject.
    public var plainName: String {
        var s = name.replacing(#/\s*[\(\[][^\)\]]*[\)\]]/#, with: "")
        s = s.replacing(#/(?i)\b(WiSe|SoSe|WS|SS|Wintersemester|Sommersemester)\s*\d{2,4}(\s*/\s*\d{2,4})?/#, with: "")
        // A code in front or behind: "MA9411 - Mathematik 1".
        s = s.replacing(#/^\s*[A-Z]{2,}[A-Z\-]*\d{2,}\w*\s*[:\-–]?\s+/#, with: "")
        s = s.replacing(#/\s+/#, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–:,|/"))
        return s.isEmpty ? name : s
    }
}

/// A file in Moodle that the app knows. One the student deleted stays in this list, so it does not come back.
public struct MoodleFile: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Taken: `note` is the file in the app, as long as the student keeps it.
        case taken
        /// Videos, sound, archives and everything else the app can't show.
        case otherKind
        case tooBig
        /// Could not be loaded; tried again next time.
        case failed
        /// A link or a book: opens in the browser only.
        case link
    }

    /// Stays the same when the lecturer replaces the file: the activity, and the path for those that hold several files.
    public var id: String
    public var course: Int
    public var name: String
    public var title: String
    public var url: String
    public var state: State
    /// Moodle's fingerprint of the content.
    public var tag: String?
    public var size: Int
    public var checked: Date
    public var note: UUID?

    public init(id: String, course: Int, name: String, title: String, url: String, state: State, tag: String? = nil, size: Int = 0, checked: Date, note: UUID? = nil) {
        (self.id, self.course, self.name, self.title, self.url, self.state) = (id, course, name, title, url, state)
        (self.tag, self.size, self.checked, self.note) = (tag, size, checked, note)
    }
}

// MARK: Talking to Moodle

public struct MoodleRequest: Sendable, Equatable {
    public enum Method: String, Sendable { case get = "GET", head = "HEAD", post = "POST" }
    public var url: URL
    public var method: Method
    public var contentType: String?
    public var body: Data?
    /// Goes to a temporary file instead of into memory.
    public var toFile = false

    public init(url: URL, method: Method = .get, contentType: String? = nil, body: Data? = nil, toFile: Bool = false) {
        (self.url, self.method, self.contentType, self.body, self.toFile) = (url, method, contentType, body, toFile)
    }
}

public struct MoodleResponse: Sendable {
    /// After all redirects.
    public var url: URL
    public var status: Int
    /// Names in small letters.
    public var headers: [String: String]
    public var data: Data
    public var file: URL?

    public init(url: URL, status: Int, headers: [String: String] = [:], data: Data = Data(), file: URL? = nil) {
        self.url = url
        self.status = status
        self.headers = Dictionary(headers.map { ($0.lowercased(), $1) }) { a, _ in a }
        self.data = data
        self.file = file
    }

    var html: String { String(decoding: data, as: UTF8.self) }
    var tag: String? {
        guard let t = headers["etag"]?.replacingOccurrences(of: "W/", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\" ")), !t.isEmpty else { return nil }
        // Some servers mark packed answers: "abc-gzip".
        return t.replacingOccurrences(of: "-gzip", with: "")
    }
    var size: Int { headers["content-length"].flatMap(Int.init) ?? 0 }
}

/// Sends with the student's login and follows redirects. In the app `URLSession`, in tests a script.
public protocol MoodleTransport: Sendable {
    func send(_ r: MoodleRequest) async throws -> MoodleResponse
}

public enum MoodleProblem: Error, Equatable, Sendable {
    case loggedOut, busy, offline, noMoodle, changed, full

    public var text: String {
        switch self {
        case .loggedOut: return "Moodle hat dich abgemeldet. Melde dich neu an, dann geht es weiter."
        case .busy: return "Moodle ist gerade überlastet oder wird gewartet. Versuch es später noch einmal."
        case .offline: return "Keine Verbindung zu Moodle. Bist du online?"
        case .noMoodle: return "Unter dieser Adresse antwortet kein Moodle."
        case .full: return "Auf diesem Gerät ist kein Platz mehr. Schaff etwas Platz, dann lädt die App den Rest."
        case .changed: return "Dieses Moodle antwortet anders als erwartet. Die Kurse lassen sich hier nicht lesen."
        }
    }
}

/// An activity of a course that can hold files.
public struct MoodleModule: Equatable, Sendable {
    public var id: Int
    public var kind: String
    public var title: String
    public var url: URL
}

/// A file as Moodle offers it, before the app has decided anything about it.
public struct MoodleOffer: Equatable, Sendable {
    public var id: String
    public var name: String
    public var title: String
    public var url: URL
}

/// Reads Moodle with the same requests its own pages make, one at a time. Follows Max's Nextsheet connector.
public actor MoodleClient {
    public nonisolated let root: String
    private let transport: any MoodleTransport
    /// Between two requests: never a burst.
    private let pause: Duration
    private var key: String?

    public init(root: String, transport: any MoodleTransport, pause: Duration = .milliseconds(250)) {
        (self.root, self.transport, self.pause) = (root, transport, pause)
    }

    /// Whatever a student types or pastes: "tum", "moodle.schule.de", "https://www.moodle.tum.de/my/".
    public static func root(from typed: String) -> String? {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased() == "tum" { s = "www.moodle.tum.de" }
        if !s.contains("://") { s = "https://" + s }
        guard var u = URLComponents(string: s), let host = u.host, host.contains(".") || host == "localhost", !host.contains(" "), ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return nil }
        // The login never goes over an open line.
        if host != "localhost" { u.scheme = "https" }
        u.host = host.lowercased()
        (u.query, u.fragment, u.user, u.password) = (nil, nil, nil, nil)
        u.path = u.path.replacing(#/\/(my|course|mod|login|user|calendar|index\.php|local|auth|admin|pluginfile\.php|grade|message)(\/.*)?$/#, with: "")
        while u.path.hasSuffix("/") { u.path.removeLast() }
        return u.string
    }

    /// Pages Moodle sends somebody to who is not (or not completely) logged in.
    static func isLoginPage(_ url: URL) -> Bool {
        // A file may be called "login/policy.pdf".
        !url.path.contains("/pluginfile.php/") && url.path.contains(#/\/login\/|\/idp\/|Shibboleth\.sso|\/admin\/tool\/policy\/|\/user\/(policy|edit)/#)
    }

    /// The key Moodle puts into its pages for a logged-in student. nil: nobody is logged in.
    static func sessionKey(in html: String) -> String? {
        guard let key = html.firstMatch(of: #/"sesskey":"([^"]+)"/#)?.1, !html.contains(#/<body[^>]*class="[^"]*\bnotloggedin\b/#) else { return nil }
        if let user = html.firstMatch(of: #/"userId":"?(\d+)/#)?.1, user == "0" || user == "1" { return nil }   // 1 is the guest
        return String(key)
    }

    private func send(_ r: MoodleRequest, isLogin: Bool = false) async throws -> MoodleResponse {
        try await Task.sleep(for: pause)
        let a: MoodleResponse
        do { a = try await transport.send(r) } catch is CancellationError { throw CancellationError() } catch let p as MoodleProblem { throw p } catch { throw MoodleProblem.offline }
        if a.status == 429 || a.status == 503 { throw MoodleProblem.busy }
        if Self.isLoginPage(a.url) { throw MoodleProblem.loggedOut }
        guard !isMine(a.url) else { return a }
        // Led to another server: its login page, when Moodle no longer knows the student, or a file kept elsewhere.
        a.file.map { try? FileManager.default.removeItem(at: $0) }
        guard !isLogin else { throw MoodleProblem.loggedOut }
        try await logIn()
        return MoodleResponse(url: r.url, status: 404)
    }

    private func url(_ path: String) throws -> URL {
        guard let u = URL(string: root + path) else { throw MoodleProblem.noMoodle }
        return u
    }

    /// Checks that the login works.
    public func logIn() async throws {
        let a = try await send(MoodleRequest(url: url("/my/")), isLogin: true)
        guard let k = Self.sessionKey(in: a.html) else { throw a.html.contains("\"sesskey\"") ? MoodleProblem.loggedOut : MoodleProblem.noMoodle }
        key = k
    }

    private func ask(_ method: String, _ args: JSONValue) async throws -> JSONValue {
        if key == nil { try await logIn() }
        let body: JSONValue = [["index": 0, "methodname": .string(method), "args": args]]
        let a = try await send(MoodleRequest(url: url("/lib/ajax/service.php?sesskey=\(key ?? "")&info=\(method)"), method: .post, contentType: "application/json", body: body.data))
        guard let json = JSONValue.parse(a.data) else { throw MoodleProblem.changed }
        let r = json.array.isEmpty ? json : json[0]
        guard r["error"].bool == false else {
            let code = r["exception"]["errorcode"].string ?? r["errorcode"].string ?? ""
            throw ["requireloginerror", "invalidsesskey", "servicerequireslogin", "forcepasswordchangenotice", "usernotfullysetup", "sitepolicynotagreed"].contains(code) ? MoodleProblem.loggedOut : .changed
        }
        return r["data"]
    }

    public func courses() async throws -> [MoodleCourse] {
        func load(_ which: String) async throws -> [JSONValue] {
            try await ask("core_course_get_enrolled_courses_by_timeline_classification", ["classification": .string(which), "limit": 0, "offset": 0, "sort": "fullname"])["courses"].array
        }
        // What begins soon counts too: many set up their courses before the semester starts.
        let running = Set((try await load("inprogress") + load("future")).compactMap { $0["id"].int })
        return try await load("all").compactMap { c in
            guard let id = c["id"].int, let name = c["fullname"].string else { return nil }
            return MoodleCourse(id: id, name: HTMLText.plain(name), short: HTMLText.plain(c["shortname"].string ?? ""), isRunning: running.contains(id))
        }
    }

    private static let kinds: Set<String> = ["resource", "folder", "assign", "page", "publication"]
    /// Shown to the student, but only a browser can open them.
    private static let links: Set<String> = ["url", "book"]

    public struct Contents: Equatable, Sendable {
        /// Everything that can hold files, in the order of the course.
        public var modules: [MoodleModule] = []
        public var links: [MoodleModule] = []
        /// The pages of the sections, with the activities on them.
        var sections: [(url: URL, modules: [Int])] = []

        public static func == (a: Contents, b: Contents) -> Bool { a.modules == b.modules && a.links == b.links && a.sections.map(\.url) == b.sections.map(\.url) }
    }

    public func contents(of course: Int) async throws -> Contents {
        do {
            guard let text = try await ask("core_courseformat_get_state", ["courseid": .int(course)]).string, let state = JSONValue.parse(Data(text.utf8)) else { throw MoodleProblem.changed }
            let order = Dictionary(state["section"].array.flatMap { $0["cmlist"].array.compactMap(\.int) }.enumerated().map { ($1, $0) }) { a, _ in a }
            let all = state["cm"].array.compactMap { c -> MoodleModule? in
                // A folder shown on the course page itself has no address here; `loose` finds its files.
                guard let id = c["id"].int, let kind = c["module"].string, c["uservisible"].bool != false,
                      let u = c["url"].string.flatMap({ URL(string: HTMLText.decode($0)) }), isMine(u) else { return nil }
                return MoodleModule(id: id, kind: kind, title: HTMLText.plain(c["name"].string ?? ""), url: u)
            }.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
            return Contents(modules: all.filter { Self.kinds.contains($0.kind) }, links: all.filter { Self.links.contains($0.kind) }, sections: state["section"].array.compactMap { s in
                guard let u = s["sectionurl"].string.flatMap({ URL(string: HTMLText.decode($0)) }), isMine(u), (s["number"].int ?? s["section"].int ?? 0) > 0, s["visible"].bool != false else { return nil }
                return (u, s["cmlist"].array.compactMap(\.int))
            })
        } catch MoodleProblem.changed {
            // Before Moodle 4 there is no such answer: the page of the course has the links.
            return Contents(modules: Self.modules(in: try await send(MoodleRequest(url: url("/course/view.php?id=\(course)"))).html, root: root))
        }
    }

    static func modules(in html: String, root: String) -> [MoodleModule] {
        var seen = Set<Int>(), out: [MoodleModule] = []
        // Link by link: one search over a page of two megabytes takes minutes.
        for piece in html.components(separatedBy: "<a ").dropFirst() {
            let end = piece.range(of: "</a>")?.lowerBound ?? piece.index(piece.startIndex, offsetBy: 2000, limitedBy: piece.endIndex) ?? piece.endIndex
            guard let m = piece[..<end].firstMatch(of: #/(?s)^[^>]*href="([^"]*\/mod\/(resource|folder|assign|page|publication)\/view\.php\?id=(\d+))[^"]*"[^>]*>(.*)/#) else { continue }
            guard let id = Int(m.3), seen.insert(id).inserted, let u = URL(string: HTMLText.decode(String(m.1))), u.absoluteString.hasPrefix(root) else { continue }
            // Hidden words for screen readers: "Blatt 1 Datei".
            let title = HTMLText.plain(String(m.4).replacing(#/(?s)<span class="accesshide[^"]*"[^>]*>.*?<\/span>/#, with: ""))
            out.append(MoodleModule(id: id, kind: String(m.2), title: title, url: u))
        }
        return out
    }

    /// Only this Moodle gets the student's login.
    private func isMine(_ u: URL) -> Bool { u.host?.lowercased() == URL(string: root)?.host?.lowercased() }

    /// Files on the course page itself: in its texts, and in folders that are shown there. Some courses have a page for each
    /// section; those are read too, unless the round should be short.
    public func loose(in course: Int, _ c: Contents, withSections: Bool) async throws -> [MoodleOffer] {
        let first = try await send(MoodleRequest(url: url("/course/view.php?id=\(course)"))).html
        var pages = [first]
        let isSplit = c.sections.contains { s in !s.modules.isEmpty && !s.modules.contains { first.contains("module-\($0)\"") } }
        if isSplit, withSections { for s in c.sections { pages.append(try await send(MoodleRequest(url: s.url)).html) } }
        var seen = Set<String>()
        return pages.flatMap { Self.links(in: $0, id: "c\(course)", withContext: true) }.filter {
            isMine($0.url) && !MoodleKind.isPicture($0.name) && ($0.id.contains("/section/") || $0.id.contains("/intro/") || $0.id.contains("/mod_folder/content/")) && seen.insert($0.id).inserted
        }.map { o in
            var o = o
            if o.title.filter(\.isLetter).count < 3 { o.title = "Datei " + o.title }
            return o
        }
    }

    /// The files behind an activity. For a single file Moodle leads straight to it, and only its description is fetched.
    public func offers(_ m: MoodleModule) async throws -> [(offer: MoodleOffer, answer: MoodleResponse?)] {
        if m.kind == "resource" {
            let direct = URL(string: m.url.absoluteString + "&redirect=1") ?? m.url
            let a = try await send(MoodleRequest(url: direct, method: .head))
            if a.status == 200, a.url.path.contains("pluginfile.php"), isMine(a.url) {
                return [(MoodleOffer(id: "m\(m.id)", name: Self.name(a.url), title: m.title, url: Self.clean(a.url)), a)]
            }
            // Shown inside a page: the first file there is the one.
            let page = try await send(MoodleRequest(url: direct)).html
            return Self.links(in: page, id: "m\(m.id)").filter { isMine($0.url) && $0.id.contains("/content/") }.prefix(1).map { (MoodleOffer(id: "m\(m.id)", name: $0.name, title: m.title, url: $0.url), nil) }
        }
        let page = try await send(MoodleRequest(url: m.url))
        // Sent back to the course page: a folder that is shown there.
        guard !page.url.path.contains("/course/") else { return [] }
        let found = Self.links(in: page.html, id: "m\(m.id)").filter { l in
            guard isMine(l.url) else { return false }
            // Pictures in a text are decoration. What students handed in and got back is not teaching material.
            switch m.kind {
            case "folder": return l.id.contains("/content/")
            case "page": return l.id.contains("/content/") && !MoodleKind.isPicture(l.name)
            case "assign": return l.id.contains(#/\/(introattachment|activityattachment)\//#) || l.id.contains("/intro/") && !MoodleKind.isPicture(l.name)
            default: return l.id.contains("/mod_publication/")
            }
        }
        let same = Dictionary(grouping: found, by: \.name)
        return found.map { l in
            // "01.pdf" says nothing without its folder, and "Aufgaben.pdf" in each of five folders needs the folder's name.
            let stem = HTMLText.plain((l.name as NSString).deletingPathExtension), path = l.id.components(separatedBy: "/"), folder = path.count > 4 ? path[path.count - 2] : ""
            let title = stem.filter(\.isLetter).count < 3 ? m.title + " " + stem : stem
            return (MoodleOffer(id: l.id, name: l.name, title: same[l.name]!.count > 1 && !folder.isEmpty ? "\(title) (\(folder))" : title, url: l.url), nil)
        }
    }

    /// The file's fingerprint and size, without loading it. nil: it is gone or has a new name.
    public func describe(_ url: URL) async throws -> MoodleResponse? {
        guard isMine(url) else { return nil }
        let a = try await send(MoodleRequest(url: url, method: .head))
        return a.status == 200 && a.url.path.contains("pluginfile.php") ? a : nil
    }

    public func load(_ url: URL) async throws -> MoodleResponse? {
        guard isMine(url) else { return nil }
        let a = try await send(MoodleRequest(url: url, toFile: true))
        guard a.status == 200, a.url.path.contains("pluginfile.php") else {
            a.file.map { try? FileManager.default.removeItem(at: $0) }
            return nil
        }
        return a
    }

    /// The link Moodle makes for calendar apps. It works without a login, so dates keep coming when the login has ended.
    public func calendarLink() async throws -> String? {
        if key == nil { try await logIn() }
        let form = "sesskey=\(key ?? "")&_qf__core_calendar_export_form=1&events%5Bexportevents%5D=courses&period%5Btimeperiod%5D=recentupcoming&generateurl=1"
        let html = try await send(MoodleRequest(url: url("/calendar/export.php"), method: .post, contentType: "application/x-www-form-urlencoded", body: Data(form.utf8))).html
        guard let found = html.firstMatch(of: #/https?:\/\/[^"'<\s]*\/calendar\/export_execute\.php\?[^"'<\s]*/#) else { return nil }
        let link = HTMLText.decode(String(found.0))
        return link.contains("authtoken=") && URL(string: link).map(isMine) == true ? link : nil
    }

    // MARK: Links

    /// Every stored file a page links to. The id leaves out the number that changes with each new version. On a page with
    /// several folders the number of the folder belongs to it (`withContext`).
    static func links(in html: String, id: String, withContext: Bool = false) -> [MoodleOffer] {
        var seen = Set<String>(), out: [MoodleOffer] = []
        for m in html.matches(of: #/(?:href|src|data)="([^"]*pluginfile\.php[^"]*)"/#) {
            guard let raw = URL(string: HTMLText.decode(String(m.1))) else { continue }
            let u = clean(raw)
            // /pluginfile.php/<context>/<component>/<area>/<version>/folder/name.pdf
            let parts = u.path.components(separatedBy: "pluginfile.php/").last?.components(separatedBy: "/") ?? []
            guard parts.count >= 4, let name = parts.last, !name.isEmpty else { continue }
            let isVersion = parts[2] == "content" && parts.count > 4 && parts[3].allSatisfy(\.isNumber)
            let key = ([id] + (withContext ? [parts[0]] : []) + parts[1...2] + parts.dropFirst(isVersion ? 4 : 3)).joined(separator: "/")
            if seen.insert(key).inserted { out.append(MoodleOffer(id: key, name: name, title: (name as NSString).deletingPathExtension, url: u)) }
        }
        return out
    }

    static func name(_ u: URL) -> String { u.lastPathComponent }

    static func clean(_ u: URL) -> URL {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        (c.query, c.fragment) = (nil, nil)
        return c.url ?? u
    }
}

/// What the app can do something with.
public enum MoodleKind {
    private static let pictures: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp", "svg", "bmp", "tif", "tiff"]
    private static let taken: Set<String> = ["pdf", "docx", "docm", "doc", "pptx", "pptm", "ppt", "odt", "odp", "pages", "key", "rtf", "txt", "md", "csv", "xlsx", "xls", "ods", "numbers",
                                             "png", "jpg", "jpeg", "heic", "gif", "tif", "tiff", "tex", "py", "java", "c", "h", "cpp", "m"]
    static func ending(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }
    static func isPicture(_ name: String) -> Bool { pictures.contains(ending(name)) }
    public static func isTaken(_ name: String) -> Bool { taken.contains(ending(name)) }
    /// A recording or a picture collection would fill the iPad.
    public static let maxSize = 100_000_000
}

enum HTMLText {
    private static let named = ["nbsp": " ", "quot": "\"", "lt": "<", "gt": ">", "amp": "&", "apos": "'", "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "ndash": "–", "mdash": "—"]

    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacing(#/&(?:#(\d+)|#[xX]([0-9a-fA-F]+)|([A-Za-z]+));/#) { m -> String in
            if let d = m.1.flatMap({ UInt32($0) }) ?? m.2.flatMap({ UInt32($0, radix: 16) }) { return Unicode.Scalar(d).map { String(Character($0)) } ?? "" }
            return m.3.flatMap { named[String($0)] } ?? String(m.0)
        }
    }

    /// Without tags, on one line.
    static func plain(_ s: String) -> String {
        decode(s.replacing(#/<[^>]+>/#, with: "")).replacing(#/\s+/#, with: " ").trimmingCharacters(in: .whitespaces)
    }
}
