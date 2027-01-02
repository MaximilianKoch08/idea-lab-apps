#if DEBUG
import PencilKit
import SwiftUI
import UIKit
import FaecherCore

/// What the screenshots on CI show, set up with the example's data. Debug builds only.
@MainActor
enum ScreenshotScenes {
    /// Simulator only: throws away what the app has saved and begins with these subjects.
    static func startOver(_ subjects: String) {
        #if targetEnvironment(simulator)
        let dir = URL.applicationSupportDirectory
        for name in ["faecher.json", "Hefte"] { try? FileManager.default.removeItem(at: dir.appending(path: name)) }
        MoodleLogin.remove()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let names = subjects.split(separator: ",").map(String.init)
        try? AppData(subjects: names.enumerated().map { Subject(name: $1, colorIndex: $0) }, lastSeenFeed: Date()).encoded().write(to: dir.appending(path: "faecher.json"))
        #endif
    }

    private static func moodle(_ store: Store, done: Bool) {
        store.data.subjects = ["Mathe", "Physik", "Chemie", "Technische Mechanik", "Elektro Technik", "CAX"].enumerated().map { Subject(name: $1, colorIndex: $0) }
        store.data.moodle = MoodleLink(root: "https://www.moodle.tum.de")
        store.data.takeCourses([
            MoodleCourse(id: 1, name: "Mathematik 1 (MSE) [MA9411] (WiSe 2026/27)", short: "MA9411 W26"), MoodleCourse(id: 2, name: "Technische Mechanik I: Statik", short: "TM1 W26"),
            MoodleCourse(id: 3, name: "Grundlagen der Elektrotechnik & Elektronik", short: "EI-GET"), MoodleCourse(id: 4, name: "Computer Aided Design and Production", short: "CAD W26"),
            MoodleCourse(id: 5, name: "Fachschaft MSE: Infos für Erstis", short: "FS-MSE"), MoodleCourse(id: 6, name: "Vorkurs Mathematik (SoSe 2026)", short: "VK S26", isRunning: false),
        ], now: store.now)
        store.data.assignCourse(4, to: store.data.subjects[5].id, hint: .model)
        if done {
            store.data.moodle?.isSetUp = true
            store.data.moodle?.lastSync = store.now.addingTimeInterval(-7200)
            for (i, name) in ["Blatt 1", "Blatt 2", "Blatt 3", "Vorlesung 1", "Vorlesung 2"].enumerated() {
                guard let n = store.addNotebook(subject: store.data.subjects[0].id, pdf: SelfTest.worksheet(pages: 1), title: name, course: 1) else { continue }
                store.data.settle(MoodleFile(id: "m\(i)", course: 1, name: name + ".pdf", title: name, url: "u", state: .taken, checked: store.now, note: n.id))
            }
            for (i, name) in ["Aufzeichnung_01.mp4", "Matlab.zip"].enumerated() { store.data.settle(MoodleFile(id: "x\(i)", course: 1, name: name, title: name, url: "u", state: .otherKind, checked: store.now)) }
            store.moodleMessage = "5 neue Dateien."
            store.data.settle(MoodleFile(id: "l1", course: 1, name: "Forum auf Sync+Share", title: "Forum", url: "https://www.moodle.tum.de/mod/url/view.php?id=1", state: .link, checked: store.now))
            store.data.takeCourses((store.data.moodle?.courses ?? []) + [MoodleCourse(id: 9, name: "Experimentalphysik für MSE", short: "PH W26")], now: store.now)
        }
        store.showsMoodle = true
    }

    static func run(_ scene: String, _ store: Store) async {
        guard let first = store.data.subjects.first else { return }
        let heft = store.data.notes.first { $0.isNotebook }
        switch scene {
        case "selftest": await SelfTest.run()
        case "ticked": if let open = store.data.deadlines.first(where: { $0.title.hasPrefix("Protokoll") }) { store.tickOffFromOverview(open) }
        case "dateien", "dateientyp":
            _ = store.addNotebook(subject: first.id, pdf: SelfTest.worksheet(pages: 4), title: "Übungsblatt Tangenten")
            await word(store, first.id)
        case "wordseiten":
            await word(store, first.id)
            if let n = store.data.notes.last(where: { $0.source == .file }), let url = store.ink.temporaryCopy(of: n.fileName!, note: n.id, title: n.title), let made = await store.addPages(from: n.id, at: url) { store.open(made) }
        case "moodle": moodle(store, done: false)
        case "moodlefertig": moodle(store, done: true)
        case "suche": _ = store.addNotebook(subject: first.id, pdf: SelfTest.worksheet(pages: 4), title: "Übungsblatt Tangenten")
        // A timetable from a calendar, loaded twice: since then Physik is marked as cancelled, and a lesson on Monday is gone.
        case "ausfall", "ausfalltag":
            store.data.lessons = []
            func lesson(_ title: String, _ day: Int, _ from: String, _ to: String, _ room: String, _ more: String = "") -> String {
                "BEGIN:VEVENT\nUID:\(title)\(day)\(from)\nSUMMARY:\(title)\nLOCATION:\(room)\nDTSTART;TZID=Europe/Berlin:202612\(day)T\(from)00\nDTEND;TZID=Europe/Berlin:202612\(day)T\(to)00\n\(more)END:VEVENT\n"
            }
            func plan(_ changed: Bool) -> String {
                var out = "BEGIN:VCALENDAR\n"
                for friday in [11, 18] {
                    out += lesson("Mathe LK", friday, "0745", "0915", "A 117") + lesson("Deutsch", friday, "0940", "1110", "A 204")
                    out += lesson("Physik", friday, "1130", "1300", "Ph 2", changed && friday == 11 ? "STATUS:CANCELLED\n" : "")
                }
                for monday in [14, 21] {
                    if !changed || monday != 14 { out += lesson("Geschichte", monday, "0745", "0915", "B 112") }
                    out += lesson("Deutsch", monday, "0940", "1110", "A 204") + lesson("Bio LK", monday, "1130", "1300", "Bio 1")
                }
                return out + "END:VCALENDAR"
            }
            store.importText(plan(false), quietly: true, feed: .second)
            store.importText(plan(true), quietly: true, feed: .second, compare: true)
            if scene == "ausfalltag" { store.requestedDay = Schedule.germanCalendar().date(byAdding: .day, value: 1, to: store.now) }
        case "ohneplan": store.data.lessons = []
        case "leertag", "leerwoche": (store.data.lessons, store.data.deadlines) = ([], [])
        // What a university's calendar looks like: long names, lecture and exercise, a block course, an exam.
        case "uni":
            store.data.lessons = []
            store.data.deadlines = []
            store.data.subjects = ["Mathematik 1", "Technische Mechanik", "Chemie", "Elektrotechnik"].enumerated().map { Subject(name: $1, colorIndex: $0) }
            func event(_ title: String, _ day: Int, _ from: String, _ to: String, _ room: String, _ rule: String = "") -> String {
                "BEGIN:VEVENT\nUID:\(title)\(day)\nSUMMARY:\(title)\nLOCATION:\(room)\nDTSTART;TZID=Europe/Berlin:202612\(day < 10 ? "0" : "")\(day)T\(from)00\nDTEND;TZID=Europe/Berlin:202612\(day < 10 ? "0" : "")\(day)T\(to)00\n\(rule.isEmpty ? "" : "RRULE:\(rule)\n")END:VEVENT\n"
            }
            store.importText("BEGIN:VCALENDAR\n"
                + event("Mathematik 1 für Maschinenwesen (MA9301) VO, Standardgruppe", 1, "0815", "0945", "MW 2001, Rudolf-Diesel-Hörsaal", "FREQ=WEEKLY;BYDAY=TU,TH")
                + event("Mathematik 1 (MA9301) Zentralübung", 2, "1000", "1130", "MI HS 1", "FREQ=WEEKLY")
                + event("Technische Mechanik 1 (MW1937) VO", 7, "0830", "1100", "MW 0001", "FREQ=WEEKLY")
                + event("Technische Mechanik 1 (MW1937) UE, Gruppe 7", 10, "1300", "1430", "MW 1237", "FREQ=WEEKLY")
                + event("Einführung in die Werkstoffwissenschaften VO", 9, "1315", "1445", "CH 21010")
                + event("Chemie Praktikum", 11, "0900", "1700", "CH 3. OG") + event("Klausur Elektrotechnik", 8, "1400", "1530", "Audimax") + "END:VCALENDAR", quietly: true, feed: .second)
        // The assistant beside an open file.
        case "heftassistent":
            guard let heft else { return }
            morePages(heft.id, store)
            strongAnswer(store, first.id, heft, beside: heft.id)
            store.open(store.note(heft.id)!, beside: .assistant)
        case "notizassistent":
            guard let n = store.data.notes.first(where: { $0.format != nil }) else { return }
            await store.ask("Warum heiratet Effi Innstetten?", subject: store.data.subject(n.subjectID)!, file: n.id)
            store.open(n, beside: .assistant)
        case "heft", "heftzoom", "heftstift":
            if let heft { morePages(heft.id, store); store.open(store.note(heft.id)!) }
        case "heftbild":
            guard let heft, let made = await store.storePicture(blackboard(), note: heft.id) else { return }
            store.editNotebook(heft.id) { b in
                var p = PagePicture(id: made.id, x: 330, y: 520, width: 230, height: 230 * made.size.height / made.size.width)
                p.turns = 0
                b.pages[0].pictures = [p]
            }
            morePages(heft.id, store)
            store.open(store.note(heft.id)!)
        // A PDF to write on, zoomed in: print, strokes and paper have to lie on each other.
        case "heftpdf": worksheet(store, first.id).map { store.open($0) }
        case "daneben":
            if let heft, let sheet = worksheet(store, first.id) { store.open(sheet, beside: .note(heft)) }
        case "notizdaneben":
            if let heft, let n = store.data.notes.first(where: { $0.format != nil }) { store.open(n, beside: .note(heft)) }
        case "danebenfragen":
            await store.ask("Wie stelle ich die Gleichung der Tangente auf?", subject: first)
            if let heft { store.open(heft, beside: .questions(first.id)) }
        case "notiz": store.data.notes.first { $0.format != nil }.map { store.open($0) }
        // The example's strokes are really read, then a question is asked about them.
        case "heftfrage":
            await store.finishReading(atMost: .seconds(30))
            let read = heft.flatMap { store.note($0.id) }?.notebook?.pages.first?.handwriting ?? ""
            try? read.write(to: URL.documentsDirectory.appending(path: "handwriting.txt"), atomically: true, encoding: .utf8)
            await store.ask("Wie stelle ich die Gleichung der Tangente auf?", subject: first)
            await store.ask("Und was muss ich dabei einsetzen?", subject: first)
        case "alles":
            await store.ask("Wie lautet die Kettenregel?", subject: .everything)
            await store.ask("Was macht ein Enzym in Bio?", subject: .everything)
        // How an answer of the strong model looks. Written here: no key, nothing is sent.
        case "ki", "merken":
            guard let heft else { return }
            strongAnswer(store, first.id, heft)
        // The note made from that answer.
        case "gemerkt":
            guard let heft else { return }
            strongAnswer(store, first.id, heft)
            guard let answer = store.messages(for: first.id).last else { return }
            store.keep(answer, in: nil, subject: first.id)
            store.messages(for: first.id).last.flatMap(store.keptNote).map { store.open($0) }
        case "verlauf":
            for (days, question) in [(9, "Was ist wichtig bei Effi Briest?"), (3, "Welche Regeln gelten für Ableitungen?"), (1, "Wann ist die nächste Klausur?")] {
                store.data.messages.append(ChatMessage(subjectID: Subject.everything.id, chat: UUID(), role: .student, text: question, at: store.now.addingTimeInterval(-86_400 * Double(days))))
            }
            store.newChat(for: Subject.everything.id)
            await store.ask("Was steht diese Woche an?", subject: .everything)
        // A real question, answered by whatever this device can run.
        case "ask":
            await ModelLog.probe()
            await store.ask("Welchen Fehler macht man bei der Kettenregel oft?", subject: first)
        default: break
        }
    }

    private static func strongAnswer(_ store: Store, _ subject: UUID, _ heft: Note, beside file: UUID? = nil) {
        store.newChat(for: subject, file: file)
        let chat = store.currentChat(for: subject, file: file)
        store.data.messages += [
            ChatMessage(subjectID: subject, chat: chat, file: file, role: .student, text: file == nil ? "Kannst du mir die Tangente aus dem Heft erklären?" : "Kannst du mir diese Seite erklären?", at: store.now),
            ChatMessage(subjectID: subject, chat: chat, file: file, role: .tutor, text: "**Gesucht** ist die Gerade, die den Graphen im Punkt P nur berührt [1].\n\n• **Ansatz:** t(x) = f'(a) · (x − a) + f(a) [1]\n• **Ableiten:** f(x) = 0,5x² gibt f'(x) = x, also f'(1) = 1 [1]\n• **Einsetzen:** t(x) = 1 · (x − 1) + 0,5 = x − 0,5 [1]\n\nProbe, das steht nicht im Heft: t(1) = 0,5 und f(1) = 0,5. Passt.",
                        sources: ["[1] Heft Analysis, S. 1"], at: store.now.addingTimeInterval(1), origin: .cloud, read: ReadReport(files: 1, allFiles: 4, words: 60, allWords: 420),
                        refs: [SourceRef(note: heft.id, page: 1)], model: CloudModel.claude.name),
        ]
    }

    private static func worksheet(_ store: Store, _ subject: UUID) -> Note? {
        guard let n = store.addNotebook(subject: subject, pdf: SelfTest.worksheet(pages: 4), title: "Übungsblatt Tangenten") else { return nil }
        store.inkChanged(SampleInk.worksheetAnswer, page: n.notebook!.pages[0].id, note: n.id)
        return store.note(n.id)
    }

    private static func morePages(_ id: UUID, _ store: Store) {
        store.editNotebook(id) { b in
            for _ in 0..<3 where b.pages.count < 4 { _ = b.addPage(after: b.pages.count - 1) }
            b.pages[1].texts = [PageText(x: 40, y: 40, text: "Hausaufgabe bis Montag: Blatt 7, Nr. 3–7", size: 17)]
        }
    }

    private static func word(_ store: Store, _ subject: UUID) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Zusammenfassung Ableitungen.docx")
        try? SelfTest.docx.write(to: url)
        _ = await store.addFile(url, subject: subject)
    }

    /// Something like a photo of a blackboard, drawn here so no picture has to be in the app.
    static func blackboard() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800)).image { r in
            UIColor(red: 0.13, green: 0.27, blue: 0.22, alpha: 1).setFill()
            r.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
            let chalk: [NSAttributedString.Key: Any] = [.font: UIFont(name: "ChalkboardSE-Regular", size: 64) ?? .systemFont(ofSize: 64), .foregroundColor: UIColor(white: 0.95, alpha: 1)]
            ("Tangente:" as NSString).draw(at: CGPoint(x: 70, y: 60), withAttributes: chalk)
            ("t(x) = f'(a) (x - a) + f(a)" as NSString).draw(at: CGPoint(x: 70, y: 170), withAttributes: chalk)
            let c = r.cgContext
            c.setStrokeColor(UIColor(white: 0.95, alpha: 1).cgColor)
            c.setLineWidth(6)
            c.move(to: CGPoint(x: 200, y: 720)); c.addLine(to: CGPoint(x: 1000, y: 720))
            c.move(to: CGPoint(x: 260, y: 760)); c.addLine(to: CGPoint(x: 260, y: 330))
            c.strokePath()
            c.setStrokeColor(UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1).cgColor)
            c.move(to: CGPoint(x: 300, y: 700)); c.addQuadCurve(to: CGPoint(x: 900, y: 360), control: CGPoint(x: 720, y: 710))
            c.strokePath()
        }.jpegData(compressionQuality: 0.9)!
    }
}
#endif
