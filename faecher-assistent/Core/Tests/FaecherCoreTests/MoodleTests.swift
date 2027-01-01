import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FaecherCore

/// Answers like Moodle 4.5 (taken from a real one with invented courses), for the login "ok".
private actor FakeMoodle: MoodleTransport {
    static let root = "https://moodle.test"
    var isLoggedIn = true, status = 200
    var asked: [String] = []
    /// What is behind a path: page or file, and the file's fingerprint.
    var pages: [String: String] = [:]
    var files: [String: (tag: String?, body: String)] = [:]
    /// Single files: activity → path.
    var direct: [Int: String] = [:]
    var states: [Int: String] = [:]
    var hasState = true

    func set(_ change: @Sendable (isolated FakeMoodle) -> Void) { change(self) }

    init() {
        states[2] = #"{"section":[{"id":"1","cmlist":["4","2"]},{"id":"2","cmlist":["5","6","8"]}],"cm":[\#(Self.cm(2, "resource", "Vorlesung 1")),\#(Self.cm(4, "folder", "Übungsblätter")),\#(Self.cm(5, "assign", "Hausaufgabe 3")),\#(Self.cm(6, "resource", "Aufzeichnung")),\#(Self.cm(7, "resource", "Lösung", visible: false)),\#(Self.cm(8, "url", "Livestream"))]}"#
        direct = [2: "/pluginfile.php/13/mod_resource/content/1/Vorlesung%2001.pdf", 6: "/pluginfile.php/18/mod_resource/content/1/Aufzeichnung.mp4"]
        files = ["/pluginfile.php/13/mod_resource/content/1/Vorlesung%2001.pdf": ("v1", "eins"), "/pluginfile.php/18/mod_resource/content/1/Aufzeichnung.mp4": ("film", "film"),
                 "/pluginfile.php/15/mod_folder/content/0/Blatt01.pdf": ("b1", "blatt1"), "/pluginfile.php/15/mod_folder/content/0/Weihnachten/04.pdf": ("b4", "blatt4"),
                 "/pluginfile.php/16/mod_assign/introattachment/0/Hinweise%20%28neu%29.pdf": ("h", "hinweise")]
        let link = { (p: String) in #"<a href="https://moodle.test\#(p)?forcedownload=1">x</a>"# }
        pages["/mod/folder/view.php?id=4"] = link("/pluginfile.php/15/mod_folder/content/0/Weihnachten/04.pdf") + link("/pluginfile.php/15/mod_folder/content/0/Blatt01.pdf")
        pages["/mod/assign/view.php?id=5"] = link("/pluginfile.php/16/mod_assign/introattachment/0/Hinweise%20%28neu%29.pdf") + link("/pluginfile.php/99/assignsubmission_file/submission_files/3/meine.pdf")
            + #"<img src="https://moodle.test/pluginfile.php/16/mod_assign/intro/deko.png">"#
        pages["/course/view.php?id=2"] = "<p>Willkommen</p>"
        pages["/calendar/export.php"] = #"<input type="text" id="calendarexporturl" value="https://moodle.test/calendar/export_execute.php?userid=3&amp;authtoken=abc&amp;preset_what=courses&amp;preset_time=recentupcoming" readonly />"#
    }
    private static func cm(_ id: Int, _ kind: String, _ name: String, visible: Bool = true) -> String {
        #"{"id":"\#(id)","name":"\#(name)","module":"\#(kind)","uservisible":\#(visible),"url":"https:\/\/moodle.test\/mod\/\#(kind)\/view.php?id=\#(id)","sectionid":"1"}"#
    }

    func send(_ r: MoodleRequest) async throws -> MoodleResponse {
        let path = r.url.absoluteString.replacingOccurrences(of: Self.root, with: "")
        asked.append("\(r.method.rawValue) \(path.components(separatedBy: "?sesskey").first!)")
        guard status == 200 else { return MoodleResponse(url: r.url, status: status) }
        func answer(_ s: String, at p: String? = nil, _ h: [String: String] = [:]) -> MoodleResponse { MoodleResponse(url: URL(string: Self.root + (p ?? path))!, status: 200, headers: h, data: Data(s.utf8)) }
        if path.hasPrefix("/lib/ajax") {
            guard isLoggedIn else { return answer(#"[{"error":true,"exception":{"message":"…","errorcode":"servicerequireslogin"}}]"#) }
            let call = JSONValue.parse(r.body!)![0], args = call["args"]
            switch call["methodname"].string {
            case "core_course_get_enrolled_courses_by_timeline_classification":
                let old = #",{"id":8,"fullname":"Vorkurs Mathematik (SoSe 2026)","shortname":"VK S26"}"#
                return answer(#"[{"error":false,"data":{"courses":[{"id":2,"fullname":"Mathematik 1 (MSE) [MA9411] (WiSe 2026\/27)","shortname":"MA9411 W26"},{"id":4,"fullname":"Grundlagen der Elektrotechnik &amp; Elektronik","shortname":"EI-GET"}\#(args["classification"].string == "all" ? old : "")]}}]"#)
            case "core_courseformat_get_state":
                guard hasState, let s = states[args["courseid"].int!] else { return answer(#"[{"error":true,"exception":{"errorcode":"servicenotavailable"}}]"#) }
                return MoodleResponse(url: r.url, status: 200, data: JSONValue.array([["error": false, "data": .string(s)]]).data)
            default: return answer("nix")
            }
        }
        guard isLoggedIn else { return answer("<body class=\"notloggedin\">", at: "/login/index.php") }
        if path == "/my/" { return answer(#"<script>M.cfg = {"sesskey":"k3y","userId":3};</script><body class="path-my">"#) }
        var file = path
        if let m = path.firstMatch(of: #/\/mod\/resource\/view\.php\?id=(\d+)/#) { file = direct[Int(m.1)!] ?? path }
        if let f = files[file] {
            var h = ["Content-Length": "\(f.body.utf8.count)"]
            if let t = f.tag { h["ETag"] = "\"\(t)\"" }
            var a = answer(r.method == .head ? "" : f.body, at: file, h)
            if r.toFile {
                a.file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try Data(f.body.utf8).write(to: a.file!)
            }
            return a
        }
        guard let html = pages[file] else { return MoodleResponse(url: r.url, status: 404) }
        return answer(html, at: file)
    }
}

/// What the app would do with the files.
private actor App {
    var notes: [UUID: String] = [:], settled: [String: MoodleFile] = [:], isFull = false
    func full(_ on: Bool) { isFull = on }
    func keep(_ f: MoodleFile, _ old: MoodleFile?, _ u: URL) -> MoodleSync.Kept {
        guard !isFull else { return .failed }
        let id = UUID()
        notes[id] = f.title + "=" + ((try? String(contentsOf: u, encoding: .utf8)) ?? "?")
        return .note(id)
    }
    func settle(_ f: MoodleFile) { settled[f.id] = f }
    var titles: [String] { notes.values.sorted() }
}

final class MoodleTests: XCTestCase {
    private let now = Schedule.germanCalendar().date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9))!
    private func sync(_ m: FakeMoodle, _ app: App, at: Date? = nil, thorough: Bool = true) async throws -> MoodleSync.Result {
        let client = MoodleClient(root: FakeMoodle.root, transport: m, pause: .zero)
        return try await MoodleSync(client: client, now: at ?? now, isThorough: thorough, keep: { await app.keep($0, $1, $2) }, settle: { await app.settle($0) })
            .run([MoodleCourse(id: 2, name: "Mathematik 1")], known: Array(await app.settled.values))
    }

    func testAddresses() {
        for (typed, root) in [("tum", "https://www.moodle.tum.de"), ("www.moodle.tum.de/my/", "https://www.moodle.tum.de"), (" http://Moodle.Schule.de/ ", "https://moodle.schule.de"),
                              ("https://lms.uni.de/moodle/course/view.php?id=3#a", "https://lms.uni.de/moodle"), ("http://localhost:8099/login/index.php", "http://localhost:8099")] {
            XCTAssertEqual(MoodleClient.root(from: typed), root, typed)
        }
        for typed in ["", "moodle", "meine schule.de", "ftp://a.de", "javascript://a.b"] { XCTAssertNil(MoodleClient.root(from: typed), typed) }
    }

    func testWhoIsLoggedIn() {
        XCTAssertEqual(MoodleClient.sessionKey(in: #"M.cfg = {"sesskey":"abc","userId":3}; <body class="path-my">"#), "abc")
        XCTAssertNil(MoodleClient.sessionKey(in: #"M.cfg = {"sesskey":"abc","userId":0}; <body id="x" class="path-login notloggedin">"#))
        XCTAssertNil(MoodleClient.sessionKey(in: #"M.cfg = {"sesskey":"abc","userId":1}; <body class="path-site">"#), "a guest")
        for (u, isLogin) in [("https://a.de/login/index.php", true), ("https://a.de/my/", false), ("https://a.de/admin/tool/policy/index.php", true),
                             ("https://a.de/pluginfile.php/1/mod_folder/content/0/login/policy.pdf", false)] {
            XCTAssertEqual(MoodleClient.isLoginPage(URL(string: u)!), isLogin, u)
        }
    }

    func testCoursesAndTheirNames() async throws {
        let c = try await MoodleClient(root: FakeMoodle.root, transport: FakeMoodle(), pause: .zero).courses()
        XCTAssertEqual(c.map(\.isRunning), [true, true, false])
        XCTAssertEqual(c[1].name, "Grundlagen der Elektrotechnik & Elektronik")
        XCTAssertEqual(c.map(\.plainName), ["Mathematik 1", "Grundlagen der Elektrotechnik & Elektronik", "Vorkurs Mathematik"])
        XCTAssertEqual(MoodleCourse(id: 1, name: "MW1937 - Technische Mechanik I WS 26/27").plainName, "Technische Mechanik I")
        XCTAssertEqual(MoodleCourse(id: 1, name: "[IN0001]").plainName, "[IN0001]")
    }

    func testFirstRoundBringsEverythingOnce() async throws {
        let m = FakeMoodle(), app = App()
        let first = try await sync(m, app)
        XCTAssertEqual(first.new, 4)
        var titles = await app.titles
        // A number alone gets the name of its folder. Nothing handed in, no decoration, nothing hidden.
        XCTAssertEqual(titles, ["Blatt01=blatt1", "Hinweise (neu)=hinweise", "Vorlesung 1=eins", "Übungsblätter 04=blatt4"])
        let film = await app.settled["m6"]
        XCTAssertEqual(film?.state, .otherKind)
        let loads = await m.asked.filter { $0.hasPrefix("GET /pluginfile") }.count
        XCTAssertEqual(loads, 4)

        let second = try await sync(m, app)
        XCTAssertEqual(second, MoodleSync.Result())
        titles = await app.titles
        XCTAssertEqual(titles.count, 4)
    }

    func testQuietRoundLeavesKnownFilesAlone() async throws {
        let m = FakeMoodle(), app = App()
        _ = try await sync(m, app)
        await m.set { $0.asked = [] }
        _ = try await sync(m, app, at: now.addingTimeInterval(6 * 3600), thorough: false)
        let asked = await m.asked
        // Folder and hand-in pages may list something new. The single files are not touched.
        XCTAssertFalse(asked.contains { $0.contains("pluginfile") || $0.contains("resource") }, "\(asked)")
        await m.set { $0.files["/pluginfile.php/13/mod_resource/content/1/Vorlesung%2001.pdf"] = ("v2", "zwei") }
        let next = try await sync(m, app, at: now.addingTimeInterval(24 * 3600), thorough: false)
        XCTAssertEqual(next.changed, 1)
    }

    func testReplacedRenamedAndNewFiles() async throws {
        let m = FakeMoodle(), app = App()
        _ = try await sync(m, app)
        await m.set {
            // Uploaded again: new version number, same content.
            $0.files["/pluginfile.php/15/mod_folder/content/1/Blatt01.pdf"] = ("b1", "blatt1")
            $0.pages["/mod/folder/view.php?id=4"] = #"<a href="https://moodle.test/pluginfile.php/15/mod_folder/content/1/Blatt01.pdf">"# + #"<a href="https://moodle.test/pluginfile.php/15/mod_folder/content/1/Blatt02.pdf">"#
            $0.files["/pluginfile.php/15/mod_folder/content/1/Blatt02.pdf"] = ("b2", "blatt2")
            // The single file got a new name: its old address is gone.
            $0.files["/pluginfile.php/13/mod_resource/content/1/Vorlesung%2001.pdf"] = nil
            $0.files["/pluginfile.php/13/mod_resource/content/2/Vorlesung%2001%20korrigiert.pdf"] = ("v2", "besser")
            $0.direct[2] = "/pluginfile.php/13/mod_resource/content/2/Vorlesung%2001%20korrigiert.pdf"
        }
        let r = try await sync(m, app)
        XCTAssertEqual([r.new, r.changed, r.failed], [1, 1, 0])
        let f = await app.settled["m2"]
        XCTAssertEqual(f?.name, "Vorlesung 01 korrigiert.pdf")
    }

    func testWhatFailsIsTriedAgain() async throws {
        let m = FakeMoodle(), app = App()
        await app.full(true)
        let r = try await sync(m, app)
        XCTAssertEqual([r.new, r.failed], [0, 4])
        await app.full(false)
        let again = try await sync(m, app, thorough: false)
        XCTAssertEqual(again.new, 4)
    }

    func testEndOfTheLoginAndBusyServers() async throws {
        let m = FakeMoodle(), app = App()
        await m.set { $0.isLoggedIn = false }
        do { _ = try await sync(m, app); XCTFail("nobody is logged in") } catch { XCTAssertEqual(error as? MoodleProblem, .loggedOut) }
        await m.set { $0.isLoggedIn = true; $0.status = 503 }
        do { _ = try await sync(m, app); XCTFail("maintenance") } catch { XCTAssertEqual(error as? MoodleProblem, .busy) }
    }

    /// A file that hangs costs itself, not the others. Three in a row: the connection is gone.
    func testOneFileThatHangs() async throws {
        struct Hangs: MoodleTransport {
            let m = FakeMoodle(), what: [String]
            func send(_ r: MoodleRequest) async throws -> MoodleResponse {
                if what.contains(where: r.url.absoluteString.contains) { throw URLError(.timedOut) }
                return try await m.send(r)
            }
        }
        for (what, new) in [(["Blatt01.pdf"], 3), (["resource/view.php?id=2"], 3), (["folder/view.php"], 2)] {
            let app = App(), client = MoodleClient(root: FakeMoodle.root, transport: Hangs(what: what), pause: .zero)
            let r = try await MoodleSync(client: client, now: now, isThorough: true, keep: { await app.keep($0, $1, $2) }, settle: { await app.settle($0) }).run([MoodleCourse(id: 2, name: "M")], known: [])
            XCTAssertEqual([r.new, r.failed], [new, 1], "\(what)")
        }
        let client = MoodleClient(root: FakeMoodle.root, transport: Hangs(what: ["/mod/"]), pause: .zero)
        do {
            _ = try await MoodleSync(client: client, now: now, isThorough: true, keep: { _, _, _ in .failed }, settle: { _ in }).run([MoodleCourse(id: 2, name: "M")], known: [])
            XCTFail("offline")
        } catch { XCTAssertEqual(error as? MoodleProblem, .offline) }
    }

    /// Logged out, and the login is on another server right away.
    func testLoginElsewhereDoesNotGoInCircles() async throws {
        actor Elsewhere: MoodleTransport {
            var n = 0
            func send(_ r: MoodleRequest) async throws -> MoodleResponse { n += 1; return MoodleResponse(url: URL(string: "https://login.test/oauth2")!, status: 200) }
        }
        let t = Elsewhere(), client = MoodleClient(root: FakeMoodle.root, transport: t, pause: .zero)
        do { _ = try await client.courses(); XCTFail("logged out") } catch { XCTAssertEqual(error as? MoodleProblem, .loggedOut) }
        let n = await t.n
        XCTAssertEqual(n, 1)
    }

    func testACourseTakenOutMeanwhile() async throws {
        let m = FakeMoodle(), app = App(), client = MoodleClient(root: FakeMoodle.root, transport: m, pause: .zero)
        let r = try await MoodleSync(client: client, now: now, isThorough: true, isWanted: { _ in await app.notes.count < 2 }, keep: { await app.keep($0, $1, $2) }, settle: { await app.settle($0) })
            .run([MoodleCourse(id: 2, name: "M")], known: [])
        XCTAssertEqual([r.new, r.failed], [2, 0])
        let full = MoodleSync(client: client, now: now, isThorough: true, keep: { _, _, _ in .full }, settle: { _ in })
        do { _ = try await full.run([MoodleCourse(id: 2, name: "M")], known: []); XCTFail("no room") } catch { XCTAssertEqual(error as? MoodleProblem, .full) }
    }

    /// A lecturer's file that is kept on another server is left out; it does not mean the login has ended.
    func testFilesElsewhere() async throws {
        struct Away: MoodleTransport {
            let m = FakeMoodle()
            func send(_ r: MoodleRequest) async throws -> MoodleResponse {
                r.url.absoluteString.contains("resource/view.php?id=2") ? MoodleResponse(url: URL(string: "https://cloud.test/x.pdf")!, status: 200) : try await m.send(r)
            }
        }
        let app = App(), client = MoodleClient(root: FakeMoodle.root, transport: Away(), pause: .zero)
        let r = try await MoodleSync(client: client, now: now, isThorough: true, keep: { await app.keep($0, $1, $2) }, settle: { await app.settle($0) }).run([MoodleCourse(id: 2, name: "M")], known: [])
        XCTAssertEqual(r.new, 3)
    }

    func testOlderMoodle() async throws {
        let m = FakeMoodle()
        await m.set {
            $0.hasState = false
            $0.pages["/course/view.php?id=2"] = #"""
            <a class="aalink" onclick="" href="https://moodle.test/mod/resource/view.php?id=2"><img src="x"/><span class="instancename">Vorlesung 1<span class="accesshide " > Datei</span></span></a>
            <a href="https://moodle.test/mod/forum/view.php?id=1">Forum</a>
            <a class="aalink" href="https://moodle.test/mod/folder/view.php?id=4">&Uuml;bungsbl&auml;tter</a>
            <a href="https://moodle.test/pluginfile.php/40/course/section/9/Semesterplan.pdf">Plan</a> <img src="https://moodle.test/pluginfile.php/40/course/section/9/logo.png">
            """#
            $0.files["/pluginfile.php/40/course/section/9/Semesterplan.pdf"] = ("p", "plan")
        }
        let client = MoodleClient(root: FakeMoodle.root, transport: m, pause: .zero)
        let found = try await client.contents(of: 2).modules
        XCTAssertEqual(found.map(\.title), ["Vorlesung 1", "Übungsblätter"])
        let app = App()
        _ = try await sync(m, app)
        let titles = await app.titles
        XCTAssertEqual(titles, ["Blatt01=blatt1", "Semesterplan=plan", "Vorlesung 1=eins", "Übungsblätter 04=blatt4"])
    }

    func testCalendarLink() async throws {
        let link = try await MoodleClient(root: FakeMoodle.root, transport: FakeMoodle(), pause: .zero).calendarLink()
        XCTAssertEqual(link, "https://moodle.test/calendar/export_execute.php?userid=3&authtoken=abc&preset_what=courses&preset_time=recentupcoming")
    }

    // MARK: Courses and subjects

    private let subjects = ["Mathe", "Chemie", "Physik", "Informatik", "Technische Mechanik", "Elektro Technik", "CAX"].map { Subject(name: $0) }
    private func match(_ name: String, _ short: String = "", _ s: [Subject]? = nil) -> String? { CourseMatcher.subject(for: MoodleCourse(id: 1, name: name, short: short), in: s ?? subjects)?.name }

    func testCoursesFindTheirSubjects() {
        for (course, short, subject) in [
            ("Mathematik 1 (MSE) [MA9411] (WiSe 2026/27)", "MA9411 W26", "Mathe"), ("Technische Mechanik I: Statik", "TM1 W26", "Technische Mechanik"),
            ("Grundlagen der Elektrotechnik & Elektronik", "EI-GET", "Elektro Technik"), ("Allgemeine und Anorganische Chemie (CH0630)", "CH0630", "Chemie"),
            ("Ingenieurinformatik", "", "Informatik"), ("Experimentalphysik 1", "PH9001", "Physik"), ("CAx in der Produktentstehung", "", "CAX"), ("Produktion", "CAx W26", "CAX"),
        ] as [(String, String, String?)] { XCTAssertEqual(match(course, short), subject, course) }
        for course in ["Fachschaft MSE: Infos für Erstis", "MSE Info Studiengang", "Computer Aided Design and Production", "Werkstoffkunde", "Wirtschaftsmathematik-Tutorium"] { XCTAssertNil(match(course), course) }
        let two = [Subject(name: "Mathe 1"), Subject(name: "Mathe 2")]
        XCTAssertEqual(match("Mathe 2 für Ingenieure", "", two), "Mathe 2")
    }

    func testOldSemesters() {
        for (name, isOver) in [("Mathematik 1 (WiSe 2026/27)", false), ("Mathematik 1 (WiSe 2025/26)", true), ("Statik SoSe 2026", true), ("Statik SS26", true), ("Statik WS 26/27", false), ("TM1 W26", false), ("TM1 W25", true),
                               ("Mathematik 1", false), ("Physik 2 S27", false), ("Robotik SoSe 2026, WiSe 2026/27", false)] {
            XCTAssertEqual(MoodleCourse(id: 1, name: name).isOver(now), isOver, name)
        }
    }

    func testTheModelIsAskedWithNamesOnly() async {
        struct Once: CloudTransport {
            func send(_ r: CloudRequest) async throws -> (data: Data, status: Int) {
                let text = String(decoding: r.body, as: UTF8.self)
                XCTAssertTrue(text.contains("1. Computer Aided Design") && text.contains("7. CAX"))
                return (Data(##"{"content":[{"type":"text","text":"1=7\n2=0\n3=9\nalles klar"}],"stop_reason":"end_turn","usage":{"input_tokens":1000,"output_tokens":100}}"##.utf8), 200)
            }
        }
        let c = [MoodleCourse(id: 11, name: "Computer Aided Design"), MoodleCourse(id: 12, name: "Fachschaft"), MoodleCourse(id: 13, name: "X")]
        let r = await CourseMatcher.ask(.claude, key: "k", transport: Once(), courses: c, subjects: subjects)
        XCTAssertEqual(r.found, [11: subjects[6].id])
        XCTAssertEqual(r.dollars, 0.003, accuracy: 1e-9)
    }

    func testCoursesInTheData() throws {
        var d = AppData(subjects: subjects)
        d.moodle = MoodleLink(root: "https://moodle.test")
        let ma = MoodleCourse(id: 2, name: "Mathematik 1", short: "MA9411 W26"), old = MoodleCourse(id: 8, name: "Vorkurs Mathematik", short: "VK", isRunning: false)
        d.takeCourses([ma, old], now: now)
        XCTAssertEqual(d.moodle?.course(2)?.subjectID, subjects[0].id)
        XCTAssertEqual(d.moodle?.course(2)?.hint, .name)
        XCTAssertNil(d.moodle?.course(8)?.subjectID, "older courses are not taken by themselves")

        // Its file and its date move along, a file the student put elsewhere stays there.
        let a = Note(subjectID: subjects[0].id, title: "A", body: ""), b = Note(subjectID: subjects[1].id, title: "B", body: "")
        d.notes = [a, b]
        for n in [a, b] { d.settle(MoodleFile(id: "m" + n.title, course: 2, name: "x.pdf", title: n.title, url: "u", state: .taken, checked: now, note: n.id)) }
        d.deadlines = [Deadline(subjectID: nil, title: "Blatt", kind: .abgabe, due: now, source: .calendar, course: "MA9411 W26"), Deadline(subjectID: nil, title: "Anderes", kind: .abgabe, due: now, source: .calendar, course: "XY")]
        d.matchMoodleDates()
        XCTAssertEqual(d.deadlines.map(\.subjectID), [subjects[0].id, nil])
        d.assignCourse(2, to: subjects[2].id)
        XCTAssertEqual(d.notes.map(\.subjectID), [subjects[2].id, subjects[1].id])
        XCTAssertEqual(d.deadlines.map(\.subjectID), [subjects[2].id, nil])
        XCTAssertNil(d.moodle?.course(2)?.hint)

        // Seen again: the choice stays. A course that turns up later waits for the student.
        d.moodle?.isSetUp = true
        d.takeCourses([ma, MoodleCourse(id: 9, name: "Experimentalphysik")], now: now)
        XCTAssertEqual(d.moodle?.courses.map(\.subjectID), [subjects[2].id, nil])
        XCTAssertEqual(d.moodle?.new.map(\.suggested), [subjects[2].id], "but it says so, with a suggestion")
        d.sawNewCourses()
        XCTAssertEqual(d.moodle?.new, [])
        // Missing for a while, then back: still the same subject.
        d.takeCourses([MoodleCourse(id: 9, name: "Experimentalphysik")], now: now)
        d.takeCourses([ma, MoodleCourse(id: 9, name: "Experimentalphysik")], now: now)
        XCTAssertEqual(d.moodle?.courses.map(\.subjectID), [subjects[2].id, nil])
        // Taken out, then into another subject: what was loaded before goes along.
        d.assignCourse(2, to: nil)
        XCTAssertEqual(d.notes.map(\.subjectID), [subjects[2].id, subjects[1].id])
        d.assignCourse(2, to: subjects[3].id)
        XCTAssertEqual(d.notes.map(\.subjectID), [subjects[3].id, subjects[1].id])
        d.assignCourse(2, to: subjects[2].id)

        let back = try AppData.decode(d.encoded())
        XCTAssertEqual(back.moodle, d.moodle)
        // The subject goes with its files; the course is free again.
        d.removeSubject(subjects[2].id)
        XCTAssertNil(d.moodle?.course(2)?.subjectID)
        XCTAssertEqual(d.moodle?.files.map(\.id), ["mB"])
        // A round that still runs brings nothing back.
        d.settle(MoodleFile(id: "mA", course: 2, name: "x.pdf", title: "A", url: "u", state: .taken, checked: now, note: a.id))
        XCTAssertEqual(d.moodle?.files.map(\.id), ["mB"])
    }

    /// The course says more than a word in the title. What the student has moved stays.
    func testDatesFollowTheirCourse() {
        var d = AppData(subjects: subjects)
        d.moodle = MoodleLink(root: "r", courses: [MoodleCourse(id: 1, name: "CAD", short: "CAD W26", subjectID: subjects[6].id)])
        func date(_ added: Date) -> Deadline { Deadline(subjectID: subjects[1].id, title: "Abgabe Chemie-Behälter", kind: .abgabe, due: now, source: .calendar, addedAt: added, course: "CAD W26") }
        d.deadlines = [date(now), date(now.addingTimeInterval(-86_400))]
        d.matchMoodleDates(new: now)
        XCTAssertEqual(d.deadlines.map(\.subjectID), [subjects[6].id, subjects[1].id])
    }

    func testManyNewFilesAreOneRow() {
        var d = AppData(subjects: subjects)
        func add(_ n: Int, _ s: Int, _ course: Int?) { for i in 0..<n { var x = Note(subjectID: subjects[s].id, title: "F\(i)", body: "", addedAt: now); x.moodleCourse = course; d.notes.append(x) } }
        add(12, 0, 2); add(2, 1, 5); add(1, 0, nil)
        let feed = FeedBuilder.build(d, now: now, since: now.addingTimeInterval(-60))
        XCTAssertEqual(feed.map(\.title).sorted(), ["12 neue Dateien aus Moodle", "F0", "F0", "F1"])
        XCTAssertEqual(feed.first { $0.noteID == nil }?.subjectID, subjects[0].id)
    }

    // MARK: A real Moodle

    /// Only where one runs: MOODLE_ROOT=http://localhost:8099 swift test --filter RealMoodle. Login "student".
    func testRealMoodle() async throws {
        guard let root = ProcessInfo.processInfo.environment["MOODLE_ROOT"] else { throw XCTSkip("no Moodle here") }
        let t = Live()
        let html = try await t.send(MoodleRequest(url: URL(string: root + "/login/index.php")!)).html
        let token = html.firstMatch(of: #/name="logintoken" value="([^"]+)"/#)!.1
        _ = try await t.send(MoodleRequest(url: URL(string: root + "/login/index.php")!, method: .post, contentType: "application/x-www-form-urlencoded", body: Data("logintoken=\(token)&username=student&password=Test-1234".utf8)))
        let client = MoodleClient(root: root, transport: t, pause: .milliseconds(20)), app = App()
        var d = AppData(subjects: subjects)
        d.moodle = MoodleLink(root: root)
        d.takeCourses(try await client.courses(), now: now)
        for c in d.moodle!.courses { print(c.isRunning, c.id, c.name, "|", c.short, "→", d.subject(c.subjectID)?.name ?? "–") }
        func round() async throws -> MoodleSync.Result {
            try await MoodleSync(client: client, now: now, isThorough: true, keep: { f, o, u in await app.keep(f, o, u) }, settle: { await app.settle($0) }, onProgress: { print("  ", $0.course, $0.done, $0.total) })
                .run(d.moodle!.courses, known: Array(await app.settled.values))
        }
        let first = try await round()
        for f in await app.settled.values.sorted(by: { $0.id < $1.id }) { print(f.id, f.state, f.title, "|", f.name, f.size, f.tag ?? "no tag") }
        print(first)
        let titles = await app.titles.map { $0.components(separatedBy: "=")[0] }
        for t in ["Semesterplan", "Blatt01", "Aufgaben (01)", "Aufgaben (02)", "Aufgaben (03)"] { XCTAssertTrue(titles.contains(t), t) }
        XCTAssertEqual(titles.filter { $0 == "Blatt01" }.count, 2, "one in a folder of its own page, one in a folder on the course page")
        XCTAssertEqual(d.moodle?.courses.first { $0.short == "TM2 S27" }?.isRunning, true)
        let second = try await round()
        XCTAssertEqual(second, MoodleSync.Result())
        let link = try await client.calendarLink()
        print(link ?? "no calendar link")
        let ics = try await t.send(MoodleRequest(url: URL(string: link!)!)).html
        XCTAssertEqual(ICSParser.parse(ics).first?.categories, ["MA9411 W26"])
    }

    private final class Live: MoodleTransport, @unchecked Sendable {
        let session: URLSession = { let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = HTTPCookieStorage.shared; return URLSession(configuration: c) }()
        func send(_ r: MoodleRequest) async throws -> MoodleResponse {
            var q = URLRequest(url: r.url)
            q.httpMethod = r.method.rawValue
            q.httpBody = r.body
            r.contentType.map { q.setValue($0, forHTTPHeaderField: "Content-Type") }
            let (data, a) = try await session.data(for: q), h = a as! HTTPURLResponse
            var out = MoodleResponse(url: h.url!, status: h.statusCode, headers: Dictionary(uniqueKeysWithValues: h.allHeaderFields.map { ("\($0)", "\($1)") }), data: data)
            if r.toFile { out.file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try data.write(to: out.file!) }
            return out
        }
    }
}
