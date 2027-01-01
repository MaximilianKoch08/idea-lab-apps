import Foundation
import Security
import SwiftUI
import UIKit
import WebKit
import FaecherCore

/// What keeps the student logged in to Moodle: the cookies of the login page, never a password. Only in this device's keychain.
struct MoodleLogin: Codable {
    struct Cookie: Codable {
        var name, value, domain, path: String
        var expires: Date?
        var isSecure: Bool

        init(_ c: HTTPCookie) { (name, value, domain, path, expires, isSecure) = (c.name, c.value, c.domain, c.path, c.expiresDate, c.isSecure) }

        var cookie: HTTPCookie? {
            var p: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
            if let expires { p[.expires] = expires }
            if isSecure { p[.secure] = "TRUE" }
            return HTTPCookie(properties: p)
        }
    }

    var root: String
    var cookies: [Cookie]
    /// Moodle sees the same app as on the login page.
    var agent: String?

    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "de.maxkoch.faecher.moodle", kSecAttrAccount as String: "anmeldung"]

    /// Should the keychain refuse, the login holds at least until the app is closed.
    private static var last: MoodleLogin?

    static func load() -> MoodleLogin? {
        var q = query, out: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return last }
        return (try? JSONDecoder().decode(MoodleLogin.self, from: d)) ?? last
    }

    func save() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        Self.remove()
        Self.last = self
        var q = Self.query
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func remove() {
        last = nil
        SecItemDelete(query as CFDictionary)
    }
}

/// Requests with the student's login. Nothing of it is written to the disk but the files themselves.
final class MoodleNetwork: NSObject, MoodleTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private let login: MoodleLogin
    private let storage: HTTPCookieStorage?
    private var session: URLSession!

    /// `quietly`: the automatic round waits for Wi-Fi.
    init(_ login: MoodleLogin, quietly: Bool = false) {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 900
        c.allowsExpensiveNetworkAccess = !quietly
        c.allowsConstrainedNetworkAccess = !quietly
        if let agent = login.agent { c.httpAdditionalHeaders = ["User-Agent": agent] }
        self.login = login
        storage = c.httpCookieStorage
        for k in login.cookies { k.cookie.map { c.httpCookieStorage?.setCookie($0) } }
        super.init()
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    func close() { session.finishTasksAndInvalidate() }

    /// Moodle may hand out a new cookie on the way.
    var current: MoodleLogin {
        var l = login
        if let now = storage?.cookies, !now.isEmpty { l.cookies = now.map(MoodleLogin.Cookie.init) }
        return l
    }

    func send(_ r: MoodleRequest) async throws -> MoodleResponse {
        var q = URLRequest(url: r.url)
        q.httpMethod = r.method.rawValue
        q.httpBody = r.body
        if let t = r.contentType { q.setValue(t, forHTTPHeaderField: "Content-Type") }
        func made(_ a: URLResponse, _ data: Data = Data(), _ file: URL? = nil) -> MoodleResponse {
            let h = a as? HTTPURLResponse
            return MoodleResponse(url: a.url ?? r.url, status: h?.statusCode ?? 0, headers: Dictionary((h?.allHeaderFields ?? [:]).map { ("\($0)", "\($1)") }) { a, _ in a }, data: data, file: file)
        }
        do {
            guard r.toFile else {
                let (data, a) = try await session.data(for: q)
                return made(a, data)
            }
            let (file, a) = try await session.download(for: q)
            let mine = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: file, to: mine)
            return made(a, Data(), mine)
        } catch let e as URLError where e.code == .cancelled { throw CancellationError() }
    }

    /// A question about a file stays a question when Moodle leads on to it: otherwise the whole film would come.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        var q = request
        if task.originalRequest?.httpMethod == "HEAD" { q.httpMethod = "HEAD" }
        return q
    }
}

// MARK: In the store

extension Store {
    /// Connected: the courses are known.
    var moodle: MoodleLink? { data.moodle.flatMap { $0.courses.isEmpty ? nil : $0 } }

    /// The login page is done. Reads the courses and suggests a subject for each. Returns what went wrong.
    func moodleLoggedIn(_ login: MoodleLogin) async -> String? {
        guard !isReadOnly, !isSample else { return nil }
        isFindingCourses = true
        defer { isFindingCourses = false }
        let net = MoodleNetwork(login)
        defer { net.close() }
        do {
            let fresh = try await MoodleClient(root: login.root, transport: net).courses()
            guard !fresh.isEmpty else { return "In diesem Moodle bist du noch in keinem Kurs." }
            net.current.save()
            // What is known about the files of this Moodle stays, so nothing comes twice.
            if data.moodle?.root != login.root { data.moodle = MoodleLink(root: login.root) }
            data.takeCourses(fresh, now: now)
            data.moodle?.needsLogin = false
            save()
            // The list is there; what a model thinks of the rest follows.
            if data.moodle?.isSetUp == true { loadMoodle() } else { Task { await suggestSubjects() } }
            return nil
        } catch {
            return (error as? MoodleProblem ?? .offline).text
        }
    }

    /// For courses whose name says nothing to the app a model is asked, if there is one. It gets the names, nothing else.
    private func suggestSubjects() async {
        let subjects = data.subjects, open = (data.moodle?.courses ?? []).filter { $0.isRunning && $0.subjectID == nil }
        guard !open.isEmpty else { return }
        // Nothing set up yet: the courses are the subjects.
        guard !subjects.isEmpty else {
            for c in open where c.plainName.count <= 60 { newSubject(for: c.id) }
            return
        }
        guard fixedNow == nil, answerMode.usesModel || strongModel != nil else { return }
        isSuggesting = true
        defer { isSuggesting = false }
        let strong = strongModel
        let asking = Task { @MainActor () -> [Int: UUID] in
            guard let strong else { return await AppleModel.matchCourses(open, subjects) }
            let r = await CourseMatcher.ask(strong.model, key: strong.key, transport: NetworkTransport(), courses: open, subjects: subjects)
            spent(r.dollars)
            return r.found
        }
        // Nobody waits longer than this for a suggestion.
        let end = Task { try? await Task.sleep(for: .seconds(25)); asking.cancel() }
        let found = await asking.value
        end.cancel()
        // The student may have chosen meanwhile.
        for (c, s) in found where data.moodle?.course(c)?.subjectID == nil && data.subject(s) != nil { data.assignCourse(c, to: s, hint: .model) }
        save()
    }

    func assignCourse(_ id: Int, to subject: UUID?) {
        guard !isReadOnly else { return }
        data.assignCourse(id, to: subject)
        save()
        guard data.moodle?.isSetUp == true, subject != nil else { return }
        if moodleTask == nil { loadMoodle() } else { moodleAgain = true }
    }

    /// The course becomes a subject of its own.
    func newSubject(for course: Int) {
        guard !isReadOnly, let c = data.moodle?.course(course) else { return }
        let name = c.plainName
        if !data.subjects.contains(where: { $0.name == name }) { addSubject(name: name, aliases: []) }
        if let s = data.subjects.first(where: { $0.name == name }) { assignCourse(course, to: s.id) }
    }

    func setUpMoodle() {
        guard data.moodle != nil, !isReadOnly else { return }
        for i in data.moodle!.courses.indices { data.moodle!.courses[i].hint = nil }
        data.sawNewCourses()
        data.moodle?.isSetUp = true
        save()
        loadMoodle()
    }

    /// Goes through the chosen courses. Quietly: on its own, in Wi-Fi only, and without a word when it does not work.
    func loadMoodle(quietly: Bool = false) {
        guard moodleTask == nil, !isSample, isLoaded, !isReadOnly, let link = moodle, link.isSetUp, !link.needsLogin || !quietly else { return }
        guard let login = MoodleLogin.load(), login.root == link.root else {
            data.moodle?.needsLogin = true
            save()
            return
        }
        moodleMessage = nil
        moodleProgress = MoodleSync.Progress(course: "", done: 0, total: 0)
        data.moodle?.unfinished = quietly && link.unfinished != .byHand ? .quiet : .byHand
        save()
        // Several minutes for a whole semester: the screen stays on while somebody waits for it.
        if !quietly {
            UIApplication.shared.isIdleTimerDisabled = true
            lastMoodleByHand = now
        }
        moodleTask = Task { @MainActor in
            repeat {
                moodleAgain = false
                await moodleRound(login, quietly: quietly)
            } while moodleAgain && !Task.isCancelled && data.moodle?.needsLogin != true
            moodleProgress = nil
            moodleTask = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func stopMoodle() { moodleTask?.cancel() }

    /// "Anhalten": the rest comes with the next round, not at once.
    func pauseMoodle() {
        data.moodle?.unfinished = nil
        stopMoodle()
        moodleMessage = "Angehalten. Den Rest lädt die App beim nächsten Mal."
        save()
    }

    private func moodleRound(_ login: MoodleLogin, quietly: Bool) async {
        let net = MoodleNetwork(login, quietly: quietly), client = MoodleClient(root: login.root, transport: net)
        // Leaving the app for a moment does not stop it at once.
        let background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.stopMoodle() }
        defer {
            net.close()
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
        do {
            let fresh = try await client.courses()
            if !fresh.isEmpty { data.takeCourses(fresh, now: now) }
            if data.moodle?.hasAskedForDates == false {
                do {
                    let link = data.calendarURL == nil ? try await client.calendarLink() : nil
                    data.moodle?.hasAskedForDates = true
                    if let link { await importCalendar(from: link, feed: .first, quietly: true) }
                } catch let p as MoodleProblem where p != .loggedOut {}   // tried again next time
            }
            let sync = MoodleSync(client: client, now: Date(), isThorough: !quietly,
                                  isWanted: { [weak self] id in await self?.data.moodle?.course(id)?.subjectID != nil },
                                  keep: { [weak self] f, old, url in await self?.keepMoodleFile(f, old: old, at: url) ?? .failed },
                                  settle: { [weak self] f in await self?.settleMoodleFile(f) },
                                  onProgress: { [weak self] p in await self?.showMoodle(p) })
            let r = try await sync.run(data.moodle?.loaded ?? [], known: data.moodle?.files ?? [])
            data.moodle?.lastSync = Date()
            data.moodle?.needsLogin = false
            data.moodle?.unfinished = nil
            net.current.save()
            if !quietly || r.new + r.changed > 0 { moodleMessage = Self.summary(r) }
            dataChanged = true
            saveSoon()
        } catch {
            if let p = error as? MoodleProblem {
                if p == .loggedOut { data.moodle?.needsLogin = true }
                if !quietly || p == .full { moodleMessage = p.text }
            }
            dataChanged = true
            saveSoon()
        }
    }

    private func showMoodle(_ p: MoodleSync.Progress) { if moodleTask != nil { moodleProgress = p } }

    private func settleMoodleFile(_ f: MoodleFile) {
        data.settle(f)
        dataChanged = true
        saveSoon()
    }

    static func summary(_ r: MoodleSync.Result) -> String {
        func files(_ n: Int) -> String { n == 1 ? "1 Datei" : "\(n) Dateien" }
        var s = r.new == 0 && r.changed == 0 ? (r.failed == 0 ? "Alles ist auf dem neuesten Stand." : "") : [r.new > 0 ? (r.new == 1 ? "1 neue Datei" : "\(r.new) neue Dateien") : nil, r.changed > 0 ? "\(r.changed) geändert" : nil].compactMap { $0 }.joined(separator: ", ") + "."
        if r.failed > 0 { s += " \(files(r.failed)) \(r.failed == 1 ? "ließ" : "ließen") sich nicht laden. Die App versucht es beim nächsten Mal wieder." }
        if !r.unread.isEmpty { s += " Nicht lesbar: \(r.unread.joined(separator: ", "))." }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// A loaded file goes into the course's subject. A new version never replaces pages the student has written on.
    private func keepMoodleFile(_ f: MoodleFile, old: MoodleFile?, at url: URL) async -> MoodleSync.Kept {
        guard let subject = data.moodle?.course(f.course)?.subjectID, data.subject(subject) != nil else { return .failed }
        let before = old?.note.flatMap { note($0) }
        // Deleted by the student: a new version is not wanted either.
        if let id = old?.note, before == nil { return .unwanted(id) }
        // Loaded already, but the app was closed before that was noted.
        if old?.note == nil, let n = data.notes.first(where: { $0.moodleFile == f.id }) { return .note(n.id) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Only the ending matters here; a name from the network is no path.
        let named = dir.appendingPathComponent("datei." + (f.name as NSString).pathExtension.lowercased())
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: named)
        } catch { return .failed }
        isAddingMany = true
        defer { isAddingMany = false }
        guard case let .added(n) = await addFile(named, subject: before?.subjectID ?? subject, title: before?.title ?? f.title, course: f.course),
              let new = data.notes.firstIndex(where: { $0.id == n.id }) else {
            let room = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            return (room ?? .max) < Int64(max(f.size * 2, 50_000_000)) ? .full : .failed
        }
        data.notes[new].moodleFile = f.id
        if let before {
            if !before.isReadByAssistant { data.notes[new].readByAssistant = false }
            // Looked at only now: while the new file was coming in, the old one may have been opened or written on.
            if let now = note(before.id), isUntouched(now) { data.trashNote(before.id, at: self.now) } else { data.notes[new].title = "\(before.title) (neu vom \(dayLabel))" }
        }
        // In one step with the file, so none can come twice.
        var f = f
        f.note = n.id
        data.settle(f)
        dataChanged = true
        return .note(n.id)
    }

    /// Nothing of the student's is in it: no stroke, no word, no picture, no question, and it is not open.
    private func isUntouched(_ n: Note) -> Bool {
        guard n.editedAt == nil else { return false }
        openCanvases.allObjects.forEach { $0.flush() }
        guard openNote?.id != n.id, !filesOnDesk.contains(n.id), !data.messages.contains(where: { $0.file == n.id }) else { return false }
        return (n.notebook?.pages ?? []).allSatisfy { $0.texts.isEmpty && $0.pictures.isEmpty && ink.weight(page: $0.id, note: n.id) == 0 }
    }

    /// When the app opens or comes back: at most every 6 hours.
    func refreshMoodleIfDue() {
        guard fixedNow == nil, let link = moodle, link.isSetUp, !link.needsLogin else { return }
        // Cut off by a locked screen or a lost connection: goes on at once, the way it was started.
        // Hours later that could cost mobile data nobody expects: then only in Wi-Fi.
        if let cut = link.unfinished, moodleTask == nil { return loadMoodle(quietly: cut == .quiet || now.timeIntervalSince(lastMoodleByHand ?? .distantPast) > 1800) }
        guard AutoRefresh.isDue(hasLink: true, lastSuccess: link.lastSync, lastAttempt: lastMoodleAttempt, now: now) else { return }
        lastMoodleAttempt = now
        loadMoodle(quietly: true)
    }

    /// iOS gives about half a minute. What is not done by then comes next time.
    func refreshMoodleInBackground() async {
        refreshMoodleIfDue()
        guard let task = moodleTask else { return }
        let end = Task { try? await Task.sleep(for: .seconds(18)); if !Task.isCancelled { task.cancel() } }
        await task.value
        end.cancel()
    }

    /// The login and the courses go; the files stay, and so does the knowledge of which there are.
    func disconnectMoodle(withDates: Bool) {
        guard !isReadOnly else { return }
        if withDates { removeCalendar(.first) }
        stopMoodle()
        MoodleLogin.remove()
        data.moodle?.courses = []
        data.moodle?.isSetUp = false
        data.moodle?.needsLogin = false
        data.moodle?.unfinished = nil
        data.moodle?.hasAskedForDates = false
        moodleMessage = nil
        save()
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }

    /// The dates come through a link of this Moodle.
    var hasMoodleDates: Bool { data.calendarURL.flatMap { URL(string: $0)?.host?.lowercased() }.map { $0 == data.moodle?.host.lowercased() } ?? false }

    func sawNewCourses() {
        guard data.moodle?.new.isEmpty == false, !isReadOnly else { return }
        data.sawNewCourses()
        save()
    }

    func moodleFiles(_ course: Int) -> Int {
        let there = Set(data.notes.map(\.id))
        return (data.moodle?.files ?? []).filter { $0.course == course && $0.note.map(there.contains) == true }.count
    }
}
