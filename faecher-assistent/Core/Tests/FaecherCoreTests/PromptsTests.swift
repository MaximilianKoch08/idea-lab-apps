import XCTest
@testable import FaecherCore

/// `PROMPTS.md` shows what the app says to Claude and Mistral, word for word. It is written by this test, from the same code that
/// sends it: WRITE_PROMPTS=1 swift test --filter PromptsTests
final class PromptsTests: XCTestCase {
    private let ma = Subject(name: "Mathe"), tm = Subject(name: "Technische Mechanik")
    private let now = Schedule.germanCalendar().date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 10))!

    private func page() -> String {
        var sheet = Note(subjectID: tm.id, title: "Blatt 4", body: "", addedAt: now, source: .notebook)
        sheet.notebook = Notebook(pages: [NotebookPage(pdfPage: 0, pdfText: "Aufgabe 4.1: Bestimmen Sie die Stabkräfte."), NotebookPage(pdfPage: 1, pdfText: "Aufgabe 4.2: Bestimmen Sie die Auflagerkräfte.")])
        sheet.syncNotebookText()
        let rule = Note(subjectID: ma.id, title: "Kettenregel", body: "Äußere mal innere Ableitung.", addedAt: now.addingTimeInterval(-90_000), source: .typed)
        let due = Deadline(subjectID: tm.id, title: "Blatt 4", kind: .abgabe, due: now.addingTimeInterval(86_400 * 3), allDay: true)
        let all = [sheet, rule], subjects = [ma, tm], plan = ["- Mo 04.01. (in 2 Tagen): 8:15–9:45 Mathe (MW 2001), 10:00–11:30 Technische Mechanik (MW 0001)"], mine = ["- Mo 04.01. (in 2 Tagen): 10:00–11:30 Technische Mechanik (MW 0001)"]
        func block(_ s: String) -> String { "```text\n" + s + "\n```" }
        func system(_ s: Subject, _ notes: [Note], open: OpenFile? = nil) -> String {
            let shelf = CloudTutor.Shelf(notes: notes, subjects: s.isEverything ? subjects : [], first: open?.note)
            let along = open.flatMap { CloudTutor.beside($0, shelf) } ?? (s.isEverything ? nil : CloudTutor.latest(shelf))
            return CloudTutor.instructions(s, shelf, [due], subjects, now, contents: along?.text, timetable: s.isEverything ? plan : mine)
        }
        let tools = Prompts.tools.map { t in
            "**`\(t.name)`**: \(t.description)\n" + ["woerter", "datei", "seiten", "bild"].compactMap { k in t.schema["properties"][k]["description"].string.map { "- `\(k)`: \($0)" } }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        return """
        # Alles, was die App an Claude und Mistral schickt

        Diese Datei entsteht aus dem Code, der es abschickt (`Core/Sources/FaecherCore/Prompts.swift`). Ein Test schlägt an, sobald beides nicht mehr gleich ist. \
        Beide Modelle bekommen dasselbe. Dateien, Termine und Stunden in den Beispielen sind erfunden.

        ## 1. Frage auf der Übersicht

        Es gehen nur die Dateinamen mit, nach Fächern sortiert. Der ganze Systemtext:

        \(block(system(.everything, all)))

        Danach kommen der Chat bis hierher (höchstens \(CloudTutor.turnsBack) Nachrichten) und deine Frage, unverändert.

        So können die Zeilen der Listen noch aussehen:

        \(block([Prompts.file("D3", "Mitschrift", kind: Prompts.kinds[0], pages: 12, isParts: false), Prompts.file("D4", "Skript", kind: Prompts.kinds[3], pages: 9, isParts: true), Prompts.file("D5", Prompts.noTitle, kind: Prompts.kinds[2], pages: 1, isParts: false),
                 Prompts.noSubject + ":", Prompts.noFiles, Prompts.noneAllowed, Prompts.deadline("Fr 01.01.", when: Prompts.overdue, kind: "Hausaufgabe", title: "Blatt 3", subject: "Mathe"),
                 "- Mo 04.01. (in 2 Tagen): 8:15–9:45 Mathe (MW 2001)" + Prompts.cancelled].joined(separator: "\n")))

        ## 2. Frage in einem Fach

        Gleicher Text, aber nur mit Dateien, Terminen und Stunden dieses Fachs, und mit dem Inhalt der zuletzt geänderten Dateien: höchstens \(CloudTutor.latestFiles), \
        zusammen bis \(CloudTutor.latestText) Zeichen, immer ganze Dateien. Der ganze Systemtext:

        \(block(system(tm, [sheet])))

        ## 3. Frage neben einer offenen Datei

        Gleicher Text, am Ende steht die ganze offene Datei:

        \(block(system(tm, [sheet], open: OpenFile(note: sheet.id, page: 2))))

        Steht unten im Assistenten „Nur diese Datei“, heißt der vorletzte Absatz stattdessen:

        \(block(Prompts.openFile("D1", isAlone: true, missing: nil, text: "…")))

        Ist eine Datei länger als \(CloudTutor.mostText) Zeichen (etwa 300 volle Seiten), fehlen die Seiten, die am weitesten von der aufgeschlagenen weg sind:

        \(block(Prompts.openFile("D1", isAlone: false, missing: "S. 1–40", text: "…")))

        Vor deiner Frage steht dann noch diese Zeile, und die aufgeschlagene Seite hängt als Bild dran:

        \(block(Prompts.pageOnScreen("D1 S. 2", hasPicture: true) + "Deine Frage"))

        ## 4. Was das Modell selbst tun kann

        \(tools)

        ## 5. Was es darauf zurückbekommt

        Den Text der Seiten oder die Fundstellen, jeweils mit `[D2 S. 4]` davor. Dazu, wenn es passt, einer dieser Sätze:

        \(block([Prompts.noText, Prompts.nothingFound, Prompts.nameFits, Prompts.onlySimilar, Prompts.morePages(3), Prompts.picture(1), Prompts.noPicture, Prompts.noSuchFile, Prompts.noSuchPages(12),
                 Prompts.rest(40), Prompts.noSuchTool, Prompts.tooManyCalls, Prompts.answerNow].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\n")))

        ## 6. Handschrift lesen

        Nur wenn „Handschrift damit lesen“ an ist, einmal je geänderter Seite, mit der Seite als Bild:

        \(block(Prompts.handwriting))

        Dazu die Frage:

        \(block(Prompts.handwritingQuestion))

        ## 7. Moodle-Kurse den Fächern zuordnen

        Nur für Kurse, deren Name nichts verrät:

        \(block(Prompts.courses + Prompts.coursesForm))

        Dazu die Namen:

        \(block(Prompts.courseList(["Experimentalphysik für MSE"], subjects: ["Mathe", "Physik"])))

        ## 8. Prüfen, ob der Schlüssel geht

        \(block(Prompts.check + "\n\n" + Prompts.checkQuestion))

        ## 9. Grenzen und Einstellungen

        - Modelle: \(CloudModel.allCases.map { "\($0.name) (`\($0.modelID)`)" }.joined(separator: ", ")). Claude bekommt bei Fragen `effort: medium`, für Handschrift und Kurse `low`. Antwort höchstens 16.000 Tokens, mit dem Nachdenken.
        - Höchstens \(CloudTutor.rounds) Runden Nachschauen und \(CloudTutor.pictures(.claude)) Seiten als Bild je Frage, bei Mistral \(CloudTutor.pictures(.mistral)). Hat das Modell für etwa \(Int(CloudTutor.mostPerQuestion * 100)) Cent nachgeschaut, muss es antworten.
        - Gesperrte Dateien gehen nie mit, auch keine Antworten daraus.
        - Fragen wie „Was habe ich morgen?“ oder „Wann ist die nächste Klausur?“ beantwortet die App selbst, ohne Modell.

        ## 10. Zum Vergleich: Apple Intelligence

        Das kleine Modell auf dem Gerät nimmt nur wenig Text an. Deshalb sucht die App vorher höchstens sechs Stellen heraus:

        \(block(GroundedPrompt.makeInstructions(subjectName: "Mathe")))

        """
    }

    func testThePageShowsWhatIsSent() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../PROMPTS.md").standardizedFileURL
        let now = page()
        if ProcessInfo.processInfo.environment["WRITE_PROMPTS"] == "1" { try Data(now.utf8).write(to: file) }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), now, "PROMPTS.md is old: WRITE_PROMPTS=1 swift test --filter PromptsTests")
    }
}
