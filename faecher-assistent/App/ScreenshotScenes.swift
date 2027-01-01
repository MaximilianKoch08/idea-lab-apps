#if DEBUG
import PencilKit
import SwiftUI
import UIKit
import FaecherCore

/// What the screenshots on CI show, set up with the example's data. Debug builds only.
@MainActor
enum ScreenshotScenes {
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
        case "suche": _ = store.addNotebook(subject: first.id, pdf: SelfTest.worksheet(pages: 4), title: "Übungsblatt Tangenten")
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
        case "ki":
            guard let heft else { return }
            strongAnswer(store, first.id, heft)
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
