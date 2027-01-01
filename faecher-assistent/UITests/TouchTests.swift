import XCTest

/// Real touches on the iPad simulator: what `SelfTest` can't do from inside the app. The example data is used.
final class TouchTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    private func launch(_ scene: String, finger: Int? = 2, _ more: [String] = []) {
        app = XCUIApplication()
        // 1: finger and Pencil write, 2: only the Pencil, a finger scrolls. What is given here can't be changed by tapping.
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-screenshotScene", scene, "-assistentOffen", "NO"] + more
        if let finger { app.launchArguments += ["-heftFinger", "\(finger)"] }
        app.launch()
    }

    private var canvas: XCUIElement { app.scrollViews["heftseiten"] }
    private func title(_ page: Int) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Seite \(page) von")).firstMatch }

    private func strokes() -> Int { Int((canvas.value as? String ?? "").split(separator: " ").first ?? "") ?? -1 }

    private func wait(_ what: String, seconds: Double = 8, _ ok: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !ok(), Date() < end { usleep(200_000) }
        if !ok() {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.lifetime = .keepAlways
            add(shot)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(what)
        }
    }

    func testFingerScrollsThroughThePages() {
        launch("heft")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        wait("opens on page 1") { app.buttons.containing(NSPredicate(format: "label CONTAINS 'Seite 1 von 4'")).firstMatch.exists || title(1).exists }
        canvas.swipeUp(velocity: .fast)
        wait("one swipe reaches another page") { !label("Seite 1 von 4") }
        for _ in 0..<6 { canvas.swipeUp(velocity: .fast) }
        wait("the end is the last page") { label("Seite 4 von 4") }
        for _ in 0..<8 { canvas.swipeDown(velocity: .fast) }
        wait("and back") { label("Seite 1 von 4") }
        canvas.pinch(withScale: 2.2, velocity: 2)
        canvas.swipeUp()
        canvas.pinch(withScale: 0.3, velocity: -2)
        XCTAssertTrue(canvas.exists)
    }

    private func label(_ s: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch.exists
    }

    func testDrawingAndUndo() {
        launch("heft", finger: 1)
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        wait("the example's strokes are there") { strokes() > 10 }
        let before = strokes()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.6)).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.65)))
        wait("a finger draws one stroke") { strokes() == before + 1 }
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.7)).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7)))
        wait("and another") { strokes() == before + 2 }
        // (The simulator does not pass ⌘Z on to the app.)
        app.buttons["Rückgängig"].tap()
        wait("undo takes the last one away") { strokes() == before + 1 }
        app.buttons["Wiederholen"].tap()
        wait("redo brings it back") { strokes() == before + 2 }
    }

    func testTypingOnThePage() {
        launch("heft")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        app.buttons["Text und Bilder"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.78)).tap()
        app.typeText("Hallo Heft")
        let box = app.textViews.containing(NSPredicate(format: "value CONTAINS 'Hallo Heft'")).firstMatch
        wait("the text is on the page") { box.exists }
        app.buttons["Stift"].tap()
        wait("and stays there when the pen is back") { app.textViews.matching(NSPredicate(format: "value CONTAINS 'Hallo Heft'")).firstMatch.exists }
    }

    func testPictureCanBeMoved() {
        launch("heftbild")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        app.buttons["Text und Bilder"].tap()
        // The example picture lies at 330/520 on an A4 page, a bit right of the middle.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.66)).tap()
        let frame = app.descendants(matching: .any)["bildrahmen"]
        wait("a tap selects the picture") { frame.exists }
        let was = frame.frame
        frame.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).press(forDuration: 0.1, thenDragTo: frame.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)))
        wait("it follows the finger") { frame.frame.minX < was.minX - 20 }
        app.buttons["Rückgängig"].tap()
        wait("undo puts it back") { !frame.exists }
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.66)).tap()
        wait("where it was") { frame.exists && abs(frame.frame.minX - was.minX) < 3 }
        app.descendants(matching: .any)["Löschen"].firstMatch.tap()
        wait("and it can be deleted") { !frame.exists }
    }

    func testPensOfTheBar() {
        launch("heft", finger: 1)
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        wait("the example's strokes are there") { strokes() > 10 }
        let before = strokes()
        func draw() {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.72)).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.72)))
        }
        app.buttons["Textmarker"].tap()
        draw()
        wait("the marker marks") { strokes() == before + 1 }
        app.buttons["Radierer"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.68)).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.76)))
        wait("the eraser takes the stroke away") { strokes() == before }
        app.buttons["Stift"].tap()
        draw()
        wait("back to the pen") { strokes() == before + 1 }
        app.buttons["Stift"].tap()
        wait("once more opens its options") { label("Eigene Farbe") && label("Füller") }
    }

    func testTwoSideBySide() {
        launch("heft")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        app.buttons["Daneben öffnen"].tap()
        let other = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Produktregel'")).firstMatch
        wait("another file can go beside") { other.exists }
        other.tap()
        let close = app.buttons.matching(identifier: "Diese Seite schließen")
        wait("both are there") { canvas.exists && close.count == 2 }
        let half = canvas.frame.width
        close.element(boundBy: 1).tap()
        wait("closing one gives the other the screen") { canvas.frame.width > half * 1.4 }
    }

    func testAssistantBesideAFile() {
        launch("heft")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        let whole = canvas.frame.width
        app.buttons["Assistent zu dieser Datei"].tap()
        wait("it has the open file in front of it") { label("Ich habe „Heft Analysis“ vor mir") && canvas.frame.width < whole - 200 }
        ask("Was macht ein Enzym?")
        wait("nothing there, nothing in the subject", seconds: 30) { label("Dazu steht nichts in „Heft Analysis“") || label("In „Heft Analysis“ steht dazu nichts") }
        app.buttons["Neuer Chat"].tap()
        ask("Wie lautet die Kettenregel?")
        wait("another file of the subject helps", seconds: 30) { app.buttons.containing(NSPredicate(format: "label CONTAINS 'Kettenregel'")).firstMatch.exists }
        app.buttons["Weitere Dateien: Mathe LK"].tap()
        app.buttons["Nur diese Datei"].tap()
        wait("only this file") { app.buttons["Weitere Dateien: keine"].exists }
        app.buttons["Weitere Dateien: keine"].tap()
        app.buttons["Auch andere Dateien zu Mathe LK"].tap()
        wait("and the others again") { app.buttons["Weitere Dateien: Mathe LK"].exists }
        app.buttons.matching(identifier: "Assistent schließen").firstMatch.tap()
        wait("the page gets its room back") { canvas.frame.width > whole - 10 }
    }

    /// Out of sight for the assistant and back: what was typed meanwhile is still there.
    func testTypedTextStaysWhenTheAssistantNeedsTheRoom() {
        launch("notizdaneben", ["-assistentBreite", "500"])
        let text = app.textViews.containing(NSPredicate(format: "value CONTAINS 'Hauptfiguren'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        app.typeText("Neuer Satz")
        func typed() -> Bool { app.textViews.matching(NSPredicate(format: "value CONTAINS 'Neuer Satz'")).firstMatch.exists }
        wait("it is typed") { typed() }
        app.buttons.matching(identifier: "Assistent zu dieser Datei").element(boundBy: 1).tap()
        wait("only the notebook has room") { !typed() && canvas.exists }
        app.buttons.matching(NSPredicate(format: "label == 'Effi Briest: Figuren'")).firstMatch.tap()
        wait("the text is still there") { typed() }
        app.buttons.matching(identifier: "Assistent schließen").firstMatch.tap()
        wait("and both are back") { typed() && canvas.exists }
    }

    /// The iPad on its side, where there is room for two files and the assistant. Kept as pictures to look at.
    func testOnItsSide() {
        defer { XCUIDevice.shared.orientation = .portrait }
        for scene in ["heftassistent", "daneben", "deadlines"] {
            launch(scene)
            XCUIDevice.shared.orientation = .landscapeLeft
            wait("\(scene) turns", seconds: 20) { app.frame.width > app.frame.height && (scene == "deadlines" ? label("KW 50") : canvas.exists) }
            if scene == "daneben" {
                app.buttons.matching(identifier: "Assistent zu dieser Datei").element(boundBy: 1).tap()
                wait("two files and the assistant") { label("Ich habe „Heft Analysis“ vor mir") && app.buttons.matching(identifier: "Diese Seite schließen").count == 2 }
            }
            sleep(3)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            (shot.name, shot.lifetime) = ("quer-" + scene, .keepAlways)
            add(shot)
        }
    }

    /// Choices that are kept change the screen at once, not only after the next start.
    func testKeptChoicesTakeEffect() {
        launch("dateien")
        let sort = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sortiert nach'")).firstMatch
        wait("the files are there", seconds: 20) { sort.exists }
        for name in ["Name", "Typ", "Datum"] {
            sort.tap()
            app.buttons[name].firstMatch.tap()
            wait("sorted by \(name)") { sort.label == "Sortiert nach \(name)" }
        }
        launch("heft", finger: nil)
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        wait("the example's strokes are there") { strokes() > 10 }
        let before = strokes()
        func draw() {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.7)).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7)))
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        (shot.name, shot.lifetime) = ("hinweis", .keepAlways)
        add(shot)
        draw()
        sleep(1)
        XCTAssertEqual(strokes(), before, "at first the finger scrolls")
        app.buttons["Mit dem Finger schreiben"].tap()
        wait("the hint is answered") { !label("Der Finger blättert, der Apple Pencil schreibt") }
        draw()
        wait("now the finger writes") { strokes() == before + 1 }
        // The pen is chosen already, so one tap opens its options.
        app.buttons["Stift"].tap()
        let writes = app.switches["Mit dem Finger schreiben"].firstMatch
        wait("the pen's options are open") { writes.exists }
        if writes.switches.firstMatch.exists { writes.switches.firstMatch.tap() } else { writes.tap() }
        wait("the switch is off") { (writes.value as? String) == "0" }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        wait("and the options closed") { !writes.exists }
        draw()
        sleep(1)
        XCTAssertEqual(strokes(), before + 1, "and now it scrolls again")
    }

    /// The switch above the plan: one day is one column, a week has five, with and without a timetable.
    func testDayAndWeekDiffer() {
        for scene in ["deadlines", "leerwoche"] {
            launch(scene)
            let free = app.buttons.matching(NSPredicate(format: "label == 'Freie Zeit' OR label == 'Nichts eingetragen'"))
            wait("the week has five columns (\(scene))", seconds: 20) { free.count == 5 && label("KW 50") }
            app.buttons["Tag"].tap()
            wait("the day has one and says which (\(scene))") { free.count == 1 && label("Donnerstag, 10. Dezember") && !label("KW 50") }
            app.buttons["Nächster Tag"].tap()
            wait("the next day (\(scene))") { free.count == 1 && label("Freitag, 11. Dezember, Morgen") }
            app.buttons["Woche"].tap()
            wait("and back to the week (\(scene))") { free.count == 5 && label("KW 50") }
            app.buttons["Liste"].tap()
            wait("the list has no hours (\(scene))") { free.count == 0 }
            app.buttons["Woche"].tap()
            wait("the week again (\(scene))") { free.count == 5 }
            if scene == "leerwoche" {
                wait("it says how to begin") { label("Noch kein Stundenplan") }
                app.buttons["Hinweis schließen"].tap()
                wait("until that is closed") { !label("Noch kein Stundenplan") }
            }
        }
    }

    func testTimetable() {
        launch("deadlines")
        wait("the week has its lessons", seconds: 20) { label("Mathe LK, 7:45–9:15, Raum A 117") }
        wait("and the exam is in one of the next") { label("KW 50") }
        app.buttons["Nächste Woche"].tap()
        wait("next week, with the exam in its lesson") { label("KW 51") && label("Klausur Analysis: Ableitungen") }
        app.buttons["Klausur Analysis: Ableitungen"].tap()
        wait("the exam in the lesson opens") { app.navigationBars["Termin"].exists }
        app.buttons["Abbrechen"].tap()
        app.buttons["Heute"].tap()
        wait("and back") { label("KW 50") }
        // Wednesday afternoon is free.
        let day = app.buttons.matching(identifier: "Freie Zeit").element(boundBy: 2)
        day.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap()
        wait("a tap opens a new lesson") { app.staticTexts["Neue Stunde"].exists || app.navigationBars["Neue Stunde"].exists }
        app.buttons["Physik"].tap()
        app.buttons["Sichern"].tap()
        let new = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Physik, 14:'")).firstMatch
        wait("it is in the plan") { new.exists }
        new.tap()
        app.swipeUp()
        app.buttons["Stunde löschen"].tap()
        wait("it asks first") { app.buttons["In allen Wochen"].exists }
        app.buttons["In allen Wochen"].tap()
        wait("and can be deleted") { !new.exists }
    }

    func testChatsAndHistory() {
        launch("fragen")
        ask("Wie lautet die Kettenregel?")
        wait("the answer names the subject", seconds: 30) { app.buttons.containing(NSPredicate(format: "label CONTAINS 'Mathe LK'")).firstMatch.exists }
        app.buttons["Neuer Chat"].tap()
        wait("the new chat is empty") { !label("Wie lautet die Kettenregel?") }
        ask("Was macht ein Enzym?")
        wait("a second answer", seconds: 30) { app.buttons.containing(NSPredicate(format: "label CONTAINS 'Enzyme'")).firstMatch.exists }
        app.buttons["Verlauf"].tap()
        let old = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Wie lautet die Kettenregel?'")).firstMatch
        wait("the first chat is in the history") { old.exists }
        old.tap()
        wait("and opens again") { label("Wie lautet die Kettenregel?") && !label("Was macht ein Enzym?") }
    }

    private func ask(_ question: String) {
        let hint = NSPredicate(format: "placeholderValue BEGINSWITH 'Frage zu'")
        let field = app.textFields.matching(hint).firstMatch, area = app.textViews.matching(hint).firstMatch
        wait("the question field is there") { field.exists || area.exists }
        (field.exists ? field : area).tap()
        app.typeText(question)
        // The keyboard has one too, in front of ours.
        let send = app.buttons.matching(NSPredicate(format: "label == 'Senden'"))
        send.element(boundBy: send.count - 1).tap()
    }

    func testWordFileToWriteOn() {
        launch("dateien")
        let file = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Zusammenfassung Ableitungen'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 20))
        file.tap()
        let write = app.buttons["Beschreiben"]
        wait("a Word file can be written on") { write.exists }
        write.tap()
        app.buttons["Übernehmen"].tap()
        wait("its pages open", seconds: 40) { canvas.exists }
    }

    func testSortingFiles() {
        launch("dateien")
        let sort = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Sortiert nach'")).firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 20))
        sort.tap()
        app.buttons["Typ"].tap()
        wait("sorted by type there are headings") { label("Hefte") && label("PDFs, Fotos und Scans") && label("Notizen") }
    }

    func testSearchOpensThePage() {
        launch("dateien")
        let field = app.textFields["suche"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("aufgabe 3")
        let hit = app.buttons.containing(NSPredicate(format: "label CONTAINS 'S. 3'")).firstMatch
        wait("the page is found", seconds: 40) { hit.exists }
        hit.tap()
        wait("and opens there") { canvas.exists && label("Seite 3 von 4") }
    }
}
