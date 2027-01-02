import XCTest
@testable import FaecherCore

/// Answers from a script and remembers what was asked.
private actor Script: CloudTransport {
    var answers: [(String, Int)]
    var asked: [CloudRequest] = []
    init(_ answers: [(String, Int)]) { self.answers = answers }
    func send(_ request: CloudRequest) async throws -> (data: Data, status: Int) {
        asked.append(request)
        guard !answers.isEmpty else { throw URLError(.notConnectedToInternet) }
        let a = answers.removeFirst()
        return (Data(a.0.utf8), a.1)
    }
    func body(_ i: Int) -> JSONValue { JSONValue.parse(asked[i].body)! }
}

final class CloudTests: XCTestCase {
    private let ma = Subject(name: "Mathe"), tm = Subject(name: "Technische Mechanik")
    private let now = Schedule.germanCalendar().date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 18))!
    private lazy var sheet: Note = {
        var n = Note(subjectID: ma.id, title: "HA_04_Angabe", body: "", addedAt: now, source: .notebook)
        n.notebook = Notebook(pages: [NotebookPage(pdfPage: 0, pdfText: "Hausaufgabe 4.1: Das dargestellte Fachwerk besteht aus drei masselosen Stäben S1, S2 und\nS3. Es wird durch die Kraft F belastet."),
                                      NotebookPage(pdfPage: 1, pdfText: "Hausaufgabe 4.2: Bestimmen Sie die Auflagerkräfte.")])
        n.syncNotebookText()
        return n
    }()
    private lazy var other = Note(subjectID: ma.id, title: "Kettenregel", body: "Die Kettenregel ist äußere mal innere Ableitung.", addedAt: now.addingTimeInterval(-9000))

    private func tutor(_ model: CloudModel, _ s: Script, history: [ChatMessage] = [], cost: @escaping @Sendable (Double) -> Void = { _ in }) -> CloudTutor {
        CloudTutor(model: model, key: "geheim", transport: s, history: history, subjects: [ma, tm], picture: { _, p in PageImage(jpeg: Data("bild\(p)".utf8)) }, onCost: cost)
    }

    func testClaudeOpensThePagesItWants() async throws {
        let s = Script([
            (#"{"content":[{"type":"thinking","thinking":"","signature":"abc=="},{"type":"tool_use","id":"t1","name":"datei_lesen","input":{"datei":"D1","seiten":[1],"bild":true}}],"stop_reason":"tool_use","usage":{"input_tokens":1000,"output_tokens":100}}"#, 200),
            (###"{"content":[{"type":"text","text":"## Aufgabe 4.1\nGesucht sind die Stabkräfte [D1 S. 1].\n- Ansatz: Knotenschnitt, das steht nicht in den Dateien.\n- Auflager [D1 S. 2]."}],"stop_reason":"end_turn","usage":{"input_tokens":2000,"output_tokens":300,"cache_read_input_tokens":1000}}"###, 200),
        ])
        let cost = CostBox()
        let r = await tutor(.claude, s, cost: { cost.add($0) }).reply(to: "Kannst du mir die Aufgaben in der Hausaufgabe erklären?", subject: .everything, notes: [other, sheet], deadlines: [], now: now)
        XCTAssertEqual(r.origin, .cloud)
        XCTAssertEqual(r.model, "Claude Sonnet 5.6")
        // Page 2 was never opened: its mark is gone, and it is no source.
        XCTAssertEqual(r.text, "**Aufgabe 4.1**\nGesucht sind die Stabkräfte [1].\n• Ansatz: Knotenschnitt, das steht nicht in den Dateien.\n• Auflager.")
        XCTAssertEqual(r.sources, ["[1] HA_04_Angabe, S. 1"])
        XCTAssertEqual(r.refs, [SourceRef(note: sheet.id, page: 1)])
        XCTAssertEqual(r.read?.files, 1)
        XCTAssertEqual(cost.value, 0.0101, accuracy: 1e-9)   // 3000 in, 400 out, 1000 from the cache

        let first = await s.body(0), second = await s.body(1), asked = await s.asked
        XCTAssertEqual(asked[0].headers["x-api-key"], "geheim")
        XCTAssertEqual(first["model"].string, "claude-sonnet-5-6")
        // Names only, nothing of what is in the files. Settings the model refuses are not sent.
        let system = first["system"][0]["text"].string ?? ""
        XCTAssertTrue(system.contains("Dateien:\nMathe:\nD1: „HA_04_Angabe“ (PDF, Foto oder Scan, 2 Seiten)\nD2: „Kettenregel“ (Notiz, 1 Seite)\nTechnische Mechanik:\n(keine)\n"), system)
        XCTAssertTrue(system.contains("Donnerstag, 31. Dezember 2026"), system)
        XCTAssertFalse(String(decoding: asked[0].body, as: UTF8.self).contains("Fachwerk"))
        for k in ["temperature", "thinking", "tool_choice"] { XCTAssertEqual(first[k], .null) }
        // Its own turn goes back untouched, then the page as text and picture.
        XCTAssertEqual(second["messages"][1]["content"][0]["signature"].string, "abc==")
        let result = second["messages"][2]["content"][0]
        XCTAssertEqual(result["tool_use_id"].string, "t1")
        XCTAssertTrue(result["content"][0]["text"].string?.contains("masselosen Stäben") == true)
        XCTAssertEqual(result["content"][1]["source"]["data"].string, Data("bild1".utf8).base64EncodedString())
    }

    func testMistralSearchesAndGoesOnWithoutPictures() async throws {
        let s = Script([
            (#"{"choices":[{"message":{"role":"assistant","content":"","tool_calls":[{"id":"a1","type":"function","function":{"name":"suchen","arguments":"{\"woerter\":[\"kettenregel\",\"fachwerk\"]}"}},{"id":"a2","type":"function","function":{"name":"datei_lesen","arguments":"{\"datei\":\"D1\",\"seiten\":[1,9],\"bild\":true}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":100,"completion_tokens":10}}"#, 200),
            (#"{"message":"content must be a string"}"#, 422),
            (#"{"choices":[{"message":{"role":"assistant","content":[{"type":"thinking","thinking":[]},{"type":"text","text":"Äußere mal innere Ableitung [D2]. Fachwerk [D1 S. 1, D2 S. 1]."}]},"finish_reason":"stop"}],"usage":{"prompt_tokens":100,"completion_tokens":10}}"#, 200),
        ])
        let r = await tutor(.mistral, s).reply(to: "Was ist die Kettenregel?", subject: .everything, notes: [other, sheet], deadlines: [], now: now)
        XCTAssertEqual(r.text, "Äußere mal innere Ableitung [1]. Fachwerk [2][1].")
        XCTAssertEqual(r.sources, ["[1] Kettenregel", "[2] HA_04_Angabe, S. 1"])
        let asked = await s.asked, last = await s.body(2), withPictures = await s.body(1)
        XCTAssertEqual(asked[0].headers["authorization"], "Bearer geheim")
        XCTAssertEqual(last["messages"][0]["role"].string, "system")
        XCTAssertTrue(last["messages"][0]["content"].string?.contains("Mathe:\nD1") == true)
        XCTAssertTrue(withPictures["messages"][4]["content"][1]["image_url"].string?.hasPrefix("data:image/jpeg;base64,") == true)
        XCTAssertTrue(last["messages"][4]["content"].string?.contains("masselosen") == true)
        XCTAssertTrue(last["messages"][4]["content"].string?.contains("(kein Bild)") == true)
        XCTAssertEqual(last["messages"][3]["tool_call_id"].string, "a1")
    }

    func testProblemsAreSaidAndTheSearchAnswers() async {
        for (body, status, says) in [(#"{"error":{"message":"invalid x-api-key"}}"#, 401, "Der Schlüssel wird nicht angenommen"),
                                     (#"{"error":{"message":"Your credit balance is too low to access the API."}}"#, 400, "kein Guthaben"),
                                     (#"{"error":{"message":"messages: something"}}"#, 400, "Der Dienst meldet: messages: something")] {
            let r = await tutor(.claude, Script([(body, status)])).reply(to: "Was ist die Kettenregel?", subject: ma, notes: [other], deadlines: [], now: now)
            XCTAssertTrue(r.text.contains(says) && r.text.contains("äußere mal innere"), r.text)
            XCTAssertEqual(r.origin, .notes)
        }
        let offline = await tutor(.claude, Script([])).reply(to: "Was ist die Kettenregel?", subject: ma, notes: [other], deadlines: [], now: now)
        XCTAssertTrue(offline.text.contains("Keine Verbindung"), offline.text)
        let check = await CloudReader.check(model: .mistral, key: "x", transport: Script([("{}", 401)]))
        XCTAssertEqual(check, .wrongKey)
    }

    func testALongFileWithoutPagesCanBeReadToTheEnd() async throws {
        let body = (1...400).map { "Zeile \($0) mit ein paar Worten über den Impulssatz und mehr." }.joined(separator: "\n") + "\n" + String(repeating: "x", count: 12_000) + "\nGanz am Ende: Drehimpuls"
        let long = Note(subjectID: ma.id, title: "Skript", body: body, addedAt: now, source: .file)
        let shelf = CloudTutor.Shelf(notes: [long], subjects: [])
        let n = shelf.notes[0]
        XCTAssertGreaterThan(n.pageCount!, 5)
        XCTAssertTrue(shelf.list().contains("Abschnitte"), shelf.list())
        XCTAssertEqual(FileSearch.pages(of: n).map { $0.lines.joined(separator: "\n") }.joined(separator: "\n").filter { $0 != "\n" }, body.filter { $0 != "\n" })
        XCTAssertTrue(FileSearch.pages(of: n).allSatisfy { $0.lines.joined(separator: "\n").count <= 5001 })
        XCTAssertEqual(FileSearch.hits("Drehimpuls", in: [n]).first?.page, n.pageCount)
        // Parts are no pages: the source is the file.
        var seen = CloudTutor.Seen()
        seen.add(.init(note: n.id, page: 3), 0)
        let (text, refs) = CloudTutor.numbered("Das gilt [D1 S. 3]. Erfunden [1]. Im Intervall [0, 1] und in liste[1] nicht.", shelf: shelf, seen: seen)
        XCTAssertEqual(text, "Das gilt [1]. Erfunden. Im Intervall [0, 1] und in liste[1] nicht.")
        XCTAssertEqual(refs, [SourceRef(note: n.id, page: nil)])
    }

    func testTooMuchThinkingIsSaid() async {
        let r = await tutor(.claude, Script([(#"{"content":[{"type":"thinking","thinking":""}],"stop_reason":"max_tokens","usage":{}}"#, 200)]))
            .reply(to: "Was ist die Kettenregel?", subject: ma, notes: [other], deadlines: [], now: now)
        XCTAssertTrue(r.text.contains("zu lang geworden"), r.text)
    }

    func testOlderNotebooksAreReadOnceMore() throws {
        var n = Note(subjectID: ma.id, title: "Heft", body: "", addedAt: now, source: .notebook)
        n.notebook = Notebook(pages: [NotebookPage(handwriting: "Tongcntcn"), NotebookPage(pdfPage: 0, pdfText: "gedruckt"), NotebookPage(pdfPage: 1)])
        let new = String(decoding: AppData(subjects: [ma], notes: [n]).encoded(), as: UTF8.self)
        XCTAssertEqual(try AppData.decode(Data(new.utf8)).notes[0].notebook?.pagesToRead.count, 0)
        let old = new.replacingOccurrences(of: "\"schemaVersion\":\(AppData.schemaVersion)", with: "\"schemaVersion\":6")
        XCTAssertNotEqual(old, new)
        XCTAssertEqual(try AppData.decode(Data(old.utf8)).notes[0].notebook?.pages.map(\.needsReading), [true, true, false])
        var book = n.notebook!
        book.setBetterReading(book.pages[0].id, "Tangenten")
        XCTAssertEqual(book.pages[0].handwriting, "Tangenten")
        XCTAssertEqual(book.pages[0].guesses, "Tongcntcn")
    }

    func testTheChatFindsMisreadHandwritingToo() async {
        var n = Note(subjectID: ma.id, title: "Heft", body: "", addedAt: now, source: .notebook)
        n.notebook = Notebook(pages: [NotebookPage(handwriting: "Tan gente im Punkt P")])
        n.syncNotebookText()
        let r = await NotesSearchTutor().reply(to: "Was ist eine Tangente?", subject: ma, notes: [n], deadlines: [], now: now)
        XCTAssertTrue(r.text.contains("sieht das hier ähnlich aus:\n• Tan gente im Punkt P"), r.text)
        XCTAssertEqual(r.refs.count, 1)
    }

    private static let done = (#"{"content":[{"type":"text","text":"Gut [D1 S. 2]."}],"stop_reason":"end_turn","usage":{}}"#, 200)
    private func system(_ s: Script) async -> String { await s.body(0)["system"][0]["text"].string ?? "" }

    /// Max, 2 Jan: beside an open file it sees all of it, and the page on the screen.
    func testAnOpenFileGoesAlongWhole() async {
        let s = Script([Self.done, Self.done])
        var t = tutor(.claude, s)
        t.open = OpenFile(note: sheet.id, page: 2)
        let r = await t.reply(to: "Was ist hier gesucht?", subject: ma, notes: [other, sheet], deadlines: [], now: now)
        XCTAssertEqual(r.sources, ["[1] HA_04_Angabe, S. 2"])
        let sent = await system(s), question = await s.body(0)["messages"][0]["content"]
        XCTAssertTrue(sent.contains("Geöffnet ist gerade D1.") && sent.contains("Ihr ganzer Text:\n[D1 S. 1]\nHausaufgabe 4.1") && sent.contains("[D1 S. 2]\nHausaufgabe 4.2"), sent)
        XCTAssertFalse(sent.contains("äußere mal innere"))
        XCTAssertEqual(question[0]["source"]["data"].string, Data("bild2".utf8).base64EncodedString())
        XCTAssertEqual(question[1]["text"].string, "(Aufgeschlagen ist gerade D1 S. 2 (Bild 1).)\n\nWas ist hier gesucht?")
        // Turning the page changes only the question: the long part is asked again from the cache.
        t.open = OpenFile(note: sheet.id, page: 1)
        _ = await t.reply(to: "Und hier?", subject: ma, notes: [other, sheet], deadlines: [], now: now)
        let again = await s.body(1)["system"][0]["text"].string
        XCTAssertEqual(again, sent)
    }

    /// Only what no model takes is left out, around the page on the screen, and it is said.
    func testAHugeOpenFileLosesItsFarPages() {
        var n = Note(subjectID: ma.id, title: "Skript", body: "", addedAt: now, source: .notebook)
        n.notebook = Notebook(pages: (1...9).map { NotebookPage(pdfPage: $0 - 1, pdfText: "Seite \($0) " + String(repeating: "x", count: 90)) })
        n.syncNotebookText()
        let shelf = CloudTutor.Shelf(notes: [n], subjects: []), open = OpenFile(note: n.id, page: 5)
        let all = CloudTutor.beside(open, shelf)!, some = CloudTutor.beside(open, shelf, most: 350)!
        XCTAssertEqual(all.pages.count, 9)
        XCTAssertEqual(Set(some.pages.keys.map(\.page)), [4, 5, 6])
        XCTAssertTrue(some.text.contains("Es fehlen S. 1–3 und S. 7–9, die liest du selbst."), some.text)
    }

    /// What is missing of it can still be opened, and other files too.
    func testBesideAHugeFileItCanStillRead() async {
        var n = Note(subjectID: ma.id, title: "Skript", body: "", addedAt: now, source: .notebook)
        n.notebook = Notebook(pages: (1...70).map { NotebookPage(pdfPage: $0 - 1, pdfText: "Anfang \($0) " + String(repeating: "x", count: 9900)) })
        n.syncNotebookText()
        let s = Script([(#"{"content":[{"type":"tool_use","id":"t","name":"datei_lesen","input":{"datei":"D1","seiten":[70]}}],"stop_reason":"tool_use","usage":{"cache_creation_input_tokens":240000}}"#, 200), Self.done])
        var t = tutor(.claude, s)
        t.open = OpenFile(note: n.id, page: 1)
        _ = await t.reply(to: "Was steht am Ende?", subject: ma, notes: [n], deadlines: [], now: now)
        let sent = await system(s), got = await s.body(1)["messages"][2]["content"][0]["content"][0]["text"].string ?? ""
        XCTAssertTrue(sent.contains("Es fehlen S. ") && !sent.contains("Anfang 70"))
        XCTAssertTrue(got.hasPrefix("[D1 S. 70]\nAnfang 70") && !got.contains("Antworte jetzt"), String(got.suffix(200)))
    }

    /// Mistral takes only some pictures: the page on the screen stays, and what was only to be seen in the others is no source.
    func testPicturesThatWereRefusedAreNoSource() async {
        var n = sheet
        n.notebook!.pages.append(NotebookPage())
        n.syncNotebookText()
        let s = Script([(#"{"choices":[{"message":{"role":"assistant","content":"","tool_calls":[{"id":"a","type":"function","function":{"name":"datei_lesen","arguments":"{\"datei\":\"D1\",\"seiten\":[3],\"bild\":true}"}}]},"finish_reason":"tool_calls"}],"usage":{}}"#, 200),
                        (#"{"message":"too many images"}"#, 400),
                        (#"{"choices":[{"message":{"role":"assistant","content":"So [D1 S. 3] und so [D1 S. 1]."},"finish_reason":"stop"}],"usage":{}}"#, 200)])
        var t = tutor(.mistral, s)
        t.open = OpenFile(note: n.id, page: 1)
        let r = await t.reply(to: "Was ist das?", subject: ma, notes: [n], deadlines: [], now: now)
        XCTAssertEqual(r.sources, ["[1] HA_04_Angabe, S. 1"])
        let last = await s.body(2)["messages"]
        XCTAssertEqual(last[1]["content"][0]["type"].string, "image_url")
        XCTAssertTrue(last[3]["content"].string?.contains("(kein Bild)") == true)
    }

    /// In a subject: all names, and the text of the files changed last, whole ones.
    func testASubjectBringsItsLatestFiles() async {
        let s = Script([Self.done])
        let big = Note(subjectID: ma.id, title: "Skript", body: String(repeating: "viel Text ", count: 9000), addedAt: now.addingTimeInterval(60), source: .file)
        let old = (1...6).map { Note(subjectID: ma.id, title: "Alt \($0)", body: "Inhalt \($0)", addedAt: now.addingTimeInterval(-10_000 * Double($0))) }
        _ = await tutor(.claude, s).reply(to: "Was ist neu?", subject: ma, notes: old + [other, sheet, big], deadlines: [], now: now)
        let sent = await system(s)
        XCTAssertTrue(sent.contains("im Fach „Mathe“") && sent.contains("D1: „Skript“") && sent.contains("„Alt 6“"), sent)
        XCTAssertTrue(sent.contains("Inhalt der zuletzt geänderten Dateien:\n[D2 S. 1]\nHausaufgabe 4.1") && sent.contains("äußere mal innere") && sent.contains("Inhalt 3"), sent)
        XCTAssertFalse(sent.contains("viel Text") || sent.contains("Inhalt 4"), "five files, and none in pieces")
    }

    func testItReadsAWholeFile() async {
        let s = Script([(#"{"content":[{"type":"tool_use","id":"t","name":"datei_lesen","input":{"datei":"D1"}}],"stop_reason":"tool_use","usage":{}}"#, 200), Self.done])
        let r = await tutor(.claude, s).reply(to: "Was steht im Blatt?", subject: .everything, notes: [other, sheet], deadlines: [], now: now)
        let got = await s.body(1)["messages"][2]["content"][0]["content"]
        XCTAssertEqual(got[0]["text"].string, "[D1 S. 1]\nHausaufgabe 4.1: Das dargestellte Fachwerk besteht aus drei masselosen Stäben S1, S2 und\nS3. Es wird durch die Kraft F belastet.\n\n[D1 S. 2]\nHausaufgabe 4.2: Bestimmen Sie die Auflagerkräfte.")
        XCTAssertEqual(r.sources, ["[1] HA_04_Angabe, S. 2"])
    }

    func testItStopsAfterAFewRounds() async {
        let again = #"{"content":[{"type":"tool_use","id":"t","name":"suchen","input":{"woerter":["x"]}}],"stop_reason":"tool_use","usage":{}}"#
        let s = Script(Array(repeating: (again, 200), count: 20))
        let r = await tutor(.claude, s).reply(to: "Was ist die Kettenregel?", subject: ma, notes: [other], deadlines: [], now: now)
        let n = await s.asked.count
        XCTAssertEqual(n, CloudTutor.rounds)
        XCTAssertTrue(r.text.contains("zu viele Seiten"), r.text)
        let marks = await s.asked.last.map { String(decoding: $0.body, as: UTF8.self).components(separatedBy: "cache_control").count - 1 }
        XCTAssertEqual(marks, 3, "the system text, and the two newest answers of the tools")
    }

    func testTheConversationGoesAlong() {
        func m(_ r: ChatMessage.Role, _ t: String) -> ChatMessage { ChatMessage(subjectID: ma.id, role: r, text: t, at: now) }
        let id = UUID(), locked = UUID()
        XCTAssertEqual(CloudTutor.turns([m(.tutor, "alt"), m(.student, "a"), m(.tutor, "b [1][2], liste[1]"), m(.student, "c")], allowed: []).map(\.text), ["a", "b, liste[1]"])
        XCTAssertTrue(CloudTutor.turns([], allowed: []).isEmpty)
        // What came from a file that is locked now stays here, and so does the question it answered.
        var open = m(.tutor, "offen"), secret = m(.tutor, "geheim"), unnamed = m(.tutor, "ohne Quelle")
        open.refs = [SourceRef(note: id, page: 1)]
        secret.refs = [SourceRef(note: id, page: 1), SourceRef(note: locked, page: nil)]
        unnamed.read = ReadReport(files: 1, allFiles: 2, words: 5, allWords: 9)
        let chat = [m(.student, "1"), open, m(.student, "2"), secret, m(.student, "3"), unnamed]
        XCTAssertEqual(CloudTutor.turns(chat, allowed: [id], isEverythingAllowed: false).map(\.text), ["1", "offen"])
        XCTAssertEqual(CloudTutor.turns(chat, allowed: [id, locked]).count, 6)
        // It names only the one file, but had the other before it too.
        open.seen = [id, locked]
        XCTAssertTrue(CloudTutor.turns([m(.student, "1"), open], allowed: [id], isEverythingAllowed: false).isEmpty)
        let long = (0..<12).flatMap { [m(.student, "f\($0)"), m(.tutor, String(repeating: "x", count: 30_000))] }
        XCTAssertEqual(CloudTutor.turns(long, allowed: []).first?.text, "f3", "a question and its answer go together")
    }

    func testReadingHandwriting() async throws {
        let s = Script([(#"{"content":[{"type":"text","text":"F₁ = m · g\n[?] Knoten"}],"stop_reason":"end_turn","usage":{"input_tokens":1500,"output_tokens":50}}"#, 200),
                        (#"{"content":[{"type":"text","text":"LEER"}],"stop_reason":"end_turn","usage":{}}"#, 200)])
        let cost = CostBox(), page = PageImage(jpeg: Data([1]))
        let r = try await CloudReader.read(page, model: .claude, key: "k", transport: s) { cost.add($0) }
        XCTAssertEqual(r, "F₁ = m · g\n[?] Knoten")
        XCTAssertEqual(cost.value, 0.0035, accuracy: 1e-9)
        let empty = try await CloudReader.read(page, model: .claude, key: "k", transport: s) { _ in }
        XCTAssertEqual(empty, "")
        // Cut off while thinking, refused, or a service that takes no picture: never something that is not on the page.
        for (model, body, status) in [(CloudModel.claude, #"{"content":[{"type":"thinking","thinking":""}],"stop_reason":"max_tokens","usage":{"output_tokens":1000}}"#, 200),
                                      (.claude, #"{"content":[],"stop_reason":"refusal","usage":{"output_tokens":1000}}"#, 200), (.mistral, #"{"message":"no image"}"#, 422)] {
            let box = CostBox(), t = Script([(body, status), (#"{"choices":[{"message":{"role":"assistant","content":"Ich sehe keine Seite."}}]}"#, 200)])
            do { _ = try await CloudReader.read(page, model: model, key: "k", transport: t) { box.add($0) }; XCTFail(body) } catch {}
            if model == .claude { XCTAssertEqual(box.value, 0.01, accuracy: 1e-9) }
        }
        let first = await s.body(0)
        XCTAssertEqual(first["messages"][0]["content"][0]["type"].string, "image")
        XCTAssertEqual(first["tools"], .null)
    }

    func testSpending() {
        var s = CloudSpending()
        s.add(1, now: now)
        s.countAnswer(now: now)
        s.add(2.5, reading: true, now: now)
        // Handwriting has used its half, questions go on.
        XCTAssertTrue(s.isReadingUsedUp(limit: 5, now: now))
        XCTAssertFalse(s.isUsedUp(limit: 5, now: now))
        s.add(1.5, now: now)
        XCTAssertTrue(s.isUsedUp(limit: 5, now: now))
        XCTAssertEqual(s.answers, 1)
        XCTAssertFalse(s.isUsedUp(limit: 5, now: now.addingTimeInterval(86_400)))
    }

    // MARK: The search without AI

    func testBrokenLinesAreWholeSentencesAndItSaysWhatItCannot() async {
        let r = await NotesSearchTutor(isAlone: true).reply(to: "Kannst du mir die Aufgaben in der Hausaufgabe erklären?", subject: ma, notes: [sheet], deadlines: [], now: now)
        XCTAssertTrue(r.text.hasPrefix("Erklären kann ich das ohne KI nicht"), r.text)
        XCTAssertTrue(r.text.contains("Stäben S1, S2 und S3. Es wird durch die Kraft F belastet."), r.text)
    }

    func testHandwritingIsFoundAlthoughALetterIsWrong() throws {
        func book(_ read: String, _ guesses: String = "") -> Note {
            var n = Note(subjectID: ma.id, title: "Heft", body: "", addedAt: now, source: .notebook)
            n.notebook = Notebook(pages: [NotebookPage(), NotebookPage(handwriting: read, guesses: guesses)])
            n.syncNotebookText()
            return n
        }
        func found(_ q: String, _ n: Note) -> SearchHit? { FileSearch.hits(q, in: [n]).first }
        let n = book("Satz des Pythagoros\nTan gente im Punkt P\nHaus", "Satz des Pythagaras\nWendepunkl")
        XCTAssertEqual(found("Pythagoras", n)?.page, 2)
        XCTAssertEqual(found("Pythagoras", n)?.isSimilar, true)
        XCTAssertEqual(found("tangente", n)?.snippet, "Tan gente im Punkt P")
        XCTAssertNotNil(found("Wendepunkt", n))
        XCTAssertEqual(found("Haus", n)?.isSimilar, false)
        XCTAssertNil(found("Maus", n))
        XCTAssertEqual(found("Wendepunkt", n)?.snippet, "Wendepunkl")
        // Not everything that shares a few letters.
        let physics = book("Klasse 10b\nWasserdruck messen\nzu niedrig, wirkt im Rohr")
        for q in ["Masse", "Uni", "Tim", "Messung"] { XCTAssertNil(found(q, physics), q) }
        XCTAssertNil(found("Integral", n))
        XCTAssertNil(found("Pythagoras Integral", n))
        // Only handwriting is read wrongly: printed text has to match.
        XCTAssertNil(found("Kettenrogel", other))
        // Guesses are kept, but are no text of the note.
        XCTAssertFalse(n.body.contains("Pythagaras"))
        let back = try AppData.decode(AppData(subjects: [ma], notes: [n]).encoded())
        XCTAssertEqual(back.notes[0].notebook?.pages[1].guesses, n.notebook?.pages[1].guesses)
    }
}

private final class CostBox: @unchecked Sendable {
    private let lock = NSLock()
    private var sum = 0.0
    var value: Double { lock.withLock { sum } }
    func add(_ d: Double) { lock.withLock { sum += d } }
}
