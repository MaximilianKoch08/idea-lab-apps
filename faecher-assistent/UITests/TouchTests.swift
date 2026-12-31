import XCTest

/// Real touches on the iPad simulator: what `SelfTest` can't do from inside the app. The example data is used.
final class TouchTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    private func launch(_ scene: String, finger: Int = 2) {
        app = XCUIApplication()
        // 1: finger and Pencil write, 2: only the Pencil, a finger scrolls.
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-screenshotScene", scene, "-heft.finger", "\(finger)"]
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
        // The palette's own arrows. (The simulator does not pass ⌘Z on to the app.)
        app.buttons["Undo-Button"].tap()
        wait("undo takes the last one away") { strokes() == before + 1 }
        app.buttons["Redo-Button"].tap()
        wait("redo brings it back") { strokes() == before + 2 }
    }

    func testTypingOnThePage() {
        launch("heft")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        app.buttons["Text und Bilder bearbeiten"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.78)).tap()
        app.typeText("Hallo Heft")
        let box = app.textViews.containing(NSPredicate(format: "value CONTAINS 'Hallo Heft'")).firstMatch
        wait("the text is on the page") { box.exists }
        app.buttons["Mit dem Stift schreiben"].tap()
        wait("and stays there when the pen is back") { app.textViews.matching(NSPredicate(format: "value CONTAINS 'Hallo Heft'")).firstMatch.exists }
    }

    func testPictureCanBeMoved() {
        launch("heftbild")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        app.buttons["Text und Bilder bearbeiten"].tap()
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

    func testTwoSideBySide() {
        launch("heft")
        XCTAssertTrue(canvas.waitForExistence(timeout: 20))
        app.buttons["Daneben öffnen"].tap()
        let questions = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Fragen zu'")).firstMatch
        wait("the assistant can go beside") { questions.exists }
        questions.tap()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Frage zu'")).firstMatch
        let area = app.textViews.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Frage zu'")).firstMatch
        wait("notebook and questions are both there") { canvas.exists && (field.exists || area.exists) }
        let half = canvas.frame.width
        app.buttons.matching(identifier: "Diese Seite schließen").element(boundBy: 1).tap()
        wait("closing one gives the other the screen") { canvas.frame.width > half * 1.4 }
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
