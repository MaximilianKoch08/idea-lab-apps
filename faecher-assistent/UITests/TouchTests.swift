import XCTest

/// Real touches on the iPad simulator: what `SelfTest` can't do from inside the app. The example data is used.
final class TouchTests: XCTestCase {
    private var app: XCUIApplication!

    /// Only the first start of a test forgets what was chosen; within a test it has to last.
    private var fresh = ["-ohneGemerktes", "YES"]

    override func setUp() {
        continueAfterFailure = false
        // A test that fails on its side never gets to its `defer`.
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ scene: String, finger: Int? = 2, _ more: [String] = []) {
        app = XCUIApplication()
        // 1: finger and Pencil write, 2: only the Pencil, a finger scrolls. What is given here can't be changed by tapping.
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-screenshotScene", scene, "-assistentOffen", "NO"] + more + fresh
        fresh = []
        if let finger { app.launchArguments += ["-heftFinger", "\(finger)"] }
        app.launch()
    }

    private var canvas: XCUIElement { app.scrollViews["heftseiten"] }
    private func title(_ page: Int) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Seite \(page) von")).firstMatch }

    private func strokes() -> Int { Int((canvas.value as? String ?? "").split(separator: " ").first ?? "") ?? -1 }

    private func wait(_ what: String, seconds: Double = 8, _ ok: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        // Asked once each time: what was there a moment ago can be gone when the page changes.
        var isOK = ok()
        while !isOK, Date() < end { usleep(200_000); isOK = ok() }
        if !isOK {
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

    /// From the login page of a university to a file in the right subject, and what happens when the login ends. Needs ci/moodle.py.
    func testMoodle() throws {
        func server(_ path: String) -> String {
            let done = expectation(description: path)
            var text = ""
            URLSession.shared.dataTask(with: URL(string: "http://localhost:8099/test/" + path)!) { d, _, _ in text = d.map { String(decoding: $0, as: UTF8.self) } ?? ""; done.fulfill() }.resume()
            wait(for: [done], timeout: 10)
            return text
        }
        func picture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            (shot.name, shot.lifetime) = ("moodle-" + name, .keepAlways)
            add(shot)
        }
        /// `hard`: everything that happens to students with a second factor.
        func logIn(hard: Bool = false) {
            let web = app.webViews.firstMatch
            func password() {
                wait("the university's page", seconds: 30) { web.links["TUM LOGIN"].exists }
                web.links["TUM LOGIN"].tap()
                wait("the second server", seconds: 20) { web.textFields["Kennung"].exists }
                web.textFields["Kennung"].tap()
                web.textFields["Kennung"].typeText("ge12abc")
                web.secureTextFields["Passwort"].tap()
                web.secureTextFields["Passwort"].typeText("nur-ein-test")
                web.buttons["Login"].tap()
            }
            if hard {
                // The login server has forgotten the login: the app says so, and it goes on from the beginning.
                wait("the university's page", seconds: 30) { web.links["TUM LOGIN"].exists }
                picture("anmelden")
                web.links["TUM LOGIN"].tap()
                wait("the second server", seconds: 20) { web.textFields["Kennung"].exists }
                _ = server("forget")
                web.buttons["Login"].tap()
                wait("says that the login is cut off", seconds: 20) { label("Die Anmeldung wurde unterbrochen") }
                app.buttons["Ablauf für die Fehlersuche"].firstMatch.tap()
                picture("abgerissen")
                app.buttons.matching(NSPredicate(format: "label == 'Von vorn anfangen'")).allElementsBoundByIndex.last?.tap()
            }
            password()
            wait("the second factor", seconds: 20) { web.textFields["Code"].exists }
            if hard {
                // Off to another app for the code, and iOS throws WebKit's network process out meanwhile.
                XCUIDevice.shared.press(.home)
                sleep(3)
                XCTAssertEqual(server("kill"), "0", "the process was there, and is gone")
                sleep(2)
                app.activate()
                wait("the page is still there", seconds: 20) { web.textFields["Code"].isHittable }
            }
            web.textFields["Code"].tap()
            web.textFields["Code"].typeText("123456")
            if hard {
                let before = server("log").components(separatedBy: "POST step 3").count
                web.buttons["Weiter"].doubleTap()
                sleep(1)
                picture("gesendet")
                wait("back in the app", seconds: 30) { !app.buttons["Abbrechen"].exists }
                XCTAssertEqual(server("log").components(separatedBy: "POST step 3").count, before + 1, "two taps, sent once")
            } else { web.buttons["Weiter"].tap() }
        }
        func openFiles() {
            let part = app.segmentedControls.buttons["Dateien"].firstMatch
            wait("the subject's files open", seconds: 15) {
                if part.exists, !part.isSelected { part.tap() }
                return part.exists && part.isSelected
            }
        }
        func course(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fach für " + name)).firstMatch }

        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-nurFaecher", "Mathe,Elektro Technik,CAX", "-dateienSortierung", "name",
                               // Not what another test has left behind.
                               "-heftFinger", "1", "-assistentOffen", "NO"] + fresh
        app.launch()
        app.launchArguments.removeLast(2)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Moodle'")).firstMatch
        // By its symbol: the invisible buttons for ⌘1 to ⌘4 have the same names.
        func tab(_ symbol: String) { app.buttons[symbol].firstMatch.tap() }
        XCTAssertTrue(app.buttons["books.vertical"].firstMatch.waitForExistence(timeout: 30))
        tab("books.vertical")
        wait("Moodle stands above the subjects", seconds: 20) { row.exists }
        picture("faecher")
        row.tap()
        let address = app.textFields["moodleadresse"]
        wait("asks for the address") { address.exists }
        picture("start")
        address.tap()
        address.typeText("http://localhost:8099")
        app.buttons["Anmelden"].tap()
        logIn(hard: true)
        wait("the courses are there", seconds: 30) { course("Mathematik 1").exists }
        XCTAssertTrue(course("Mathematik 1").label.hasSuffix(": Mathe"))
        XCTAssertTrue(course("Grundlagen").label.hasSuffix(": Elektro Technik"))
        XCTAssertTrue(course("Fachschaft").label.hasSuffix(": nicht laden"))
        // One is chosen by hand.
        course("Computer Aided").tap()
        app.buttons["CAX"].firstMatch.tap()
        wait("the choice shows") { course("Computer Aided").label.hasSuffix(": CAX") }
        picture("kurse")
        XCTAssertFalse(server("log").contains("pluginfile"), "nothing is loaded before the student says so")
        app.buttons["Dateien aus 3 Kursen laden"].tap()
        // With the first dates iOS asks about notifications, and until that is answered nothing behind it can be seen.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.element(boundBy: 1)
        if allow.waitForExistence(timeout: 40) { allow.tap() }
        wait("everything is loaded", seconds: 90) { label("6 neue Dateien.") }
        picture("geladen")
        let log = server("log").components(separatedBy: "\n")
        XCTAssertFalse(log.contains { $0.hasPrefix("GET") && $0.hasSuffix(".mp4") }, "the film stays where it is")
        app.buttons["Fertig"].tap()

        openFiles()
        wait("its files are in the subject", seconds: 15) { label("Vorlesung 1") && label("Blatt01") && label("Hinweise zur Abgabe") }
        XCTAssertFalse(label("CAD Einführung"))
        picture("dateien")
        // One is thrown away, one is written on.
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Blatt01'")).firstMatch
        first.swipeLeft()
        app.buttons["Löschen"].firstMatch.tap()
        wait("asks first, and every file is still there") { label("„Blatt01“ löschen?") && label("Blatt02") && label("Vorlesung 1") }
        app.buttons["Löschen"].firstMatch.tap()
        wait("it is gone") { !label("Blatt01") }
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Blatt02'")).firstMatch.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.6)).press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.65)))
        wait("written on") { strokes() == 1 }
        app.buttons["Fertig"].firstMatch.tap()

        // Closed and opened again: still logged in, and nothing is loaded twice.
        app.terminate()
        app.launchArguments.removeAll { $0 == "-nurFaecher" || $0 == "Mathe,Elektro Technik,CAX" }
        app.launch()
        XCTAssertTrue(app.buttons["books.vertical"].firstMatch.waitForExistence(timeout: 30))
        tab("books.vertical")
        wait("the subjects again", seconds: 20) { row.exists }
        row.tap()
        app.buttons["Jetzt nach Neuem schauen"].tap()
        wait("the login was kept", seconds: 30) { label("Alles ist auf dem neuesten Stand.") }
        app.buttons["Fertig"].tap()
        openFiles()

        // The login ends, and there is news: a new sheet, and new versions of the two others.
        _ = server("end")
        _ = server("news")
        row.tap()
        app.buttons["Jetzt nach Neuem schauen"].tap()
        wait("says that the login has ended", seconds: 20) { label("Moodle hat dich abgemeldet") }
        picture("abgemeldet")
        app.buttons["Neu anmelden"].tap()
        logIn()
        wait("goes on by itself", seconds: 60) { label("1 neue Datei, 1 geändert.") }
        app.buttons["Fertig"].tap()
        wait("the new sheet, and the new version beside the one with writing on it", seconds: 15) { label("Blatt03") && label("Blatt02 (neu vom") }
        XCTAssertFalse(label("Blatt01"), "what was thrown away does not come back")
        picture("danach")
        tab("calendar")
        app.buttons["Liste"].tap()
        wait("the date came along", seconds: 10) { label("Hausaufgabe 3 ist fällig") }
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

    /// From the overview to the day of a cancelled lesson.
    func testCancelledLesson() {
        launch("ausfall")
        let row = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Physik entfällt, morgen'")).firstMatch
        wait("the overview says it", seconds: 20) { row.exists }
        XCTAssertTrue(label("Geschichte entfällt wohl"))
        row.tap()
        wait("the plan shows it on its day") { label("Physik, 11:30–13:00, Raum Ph 2, entfällt") }
    }

    /// An answer beside an open note goes into that note, below what was typed a moment ago.
    func testAnswerIntoANote() {
        launch("notizassistent")
        let text = app.textViews.containing(NSPredicate(format: "value CONTAINS 'Hauptfiguren'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        app.typeText("Neuer Satz")
        let keep = app.buttons["In eine Notiz"].firstMatch
        wait("the answer can be kept", seconds: 30) { keep.exists }
        keep.tap()
        wait("it asks where") { app.navigationBars["In eine Notiz"].exists }
        app.collectionViews.buttons["Effi Briest: Figuren"].firstMatch.tap()
        wait("both are in the note") { app.textViews.matching(NSPredicate(format: "value CONTAINS 'Neuer Satz' AND value CONTAINS 'Vom Assistenten' AND value CONTAINS 'Quelle'")).firstMatch.exists }
        wait("and the answer says where it is") { label("In der Notiz „Effi Briest: Figuren“") }
    }

    func testChatsAndHistory() {
        launch("overview")
        ask("Wie lautet die Kettenregel?")
        // "Mathe LK" alone is on the start page too.
        wait("the answer names the subject", seconds: 30) { app.buttons.containing(NSPredicate(format: "label CONTAINS 'Kettenregel · Mathe LK'")).firstMatch.exists }
        app.buttons["Neuer Chat"].tap()
        wait("the new chat is empty") { !label("Wie lautet die Kettenregel?") }
        ask("Was macht ein Enzym?")
        wait("a second answer", seconds: 30) { app.buttons.containing(NSPredicate(format: "label CONTAINS 'Enzyme'")).firstMatch.exists }
        app.buttons["Verlauf"].tap()
        let old = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Wie lautet die Kettenregel?'")).firstMatch
        wait("the first chat is in the history") { old.exists }
        old.tap()
        wait("and opens again") { label("Wie lautet die Kettenregel?") && !label("Was macht ein Enzym?") }
        // Back on the start page: the field is empty for the next question, and the older ones are behind "Verlauf".
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Frag etwas zu deinen Fächern'")).firstMatch, area = app.textViews.matching(NSPredicate(format: "placeholderValue == 'Frag etwas zu deinen Fächern'")).firstMatch
        wait("the start page again") { field.exists || area.exists }
        app.buttons["Verlauf"].tap()
        let second = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Was macht ein Enzym?'")).firstMatch
        wait("both are there") { second.exists && old.exists }
        second.tap()
        wait("it opens from there") { label("Was macht ein Enzym?") && !label("Wie lautet die Kettenregel?") }
    }

    private func ask(_ question: String) {
        let hint = NSPredicate(format: "placeholderValue BEGINSWITH 'Frag'")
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
