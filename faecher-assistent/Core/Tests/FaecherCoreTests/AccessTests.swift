import XCTest
@testable import FaecherCore

final class AccessTests: XCTestCase {
    let cal = Schedule.germanCalendar()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // MARK: Sales phases

    func testThisBuildLaunchesFreeWithoutPrice() {
        let policy = AccessPolicy.current
        XCTAssertEqual(policy.phase, .launchFree)
        XCTAssertFalse(policy.showsPrice)
        // Nothing is ever rationed or counted, however much was asked today.
        let used = DailyAllowance(limit: 3, day: DailyAllowance.key(date(2027, 3, 1), calendar: cal), used: 99)
        XCTAssertEqual(policy.onDeviceAccess(pass: nil, allowance: used, now: date(2027, 3, 1)), .open)
        var a = used
        policy.countFreeAnswer(&a, access: .open, now: date(2027, 3, 1))
        XCTAssertEqual(a, used)
    }

    func testPassPhaseGivesFreeTriesThenLocks() {
        let policy = AccessPolicy(phase: .schoolYearPass)
        var allowance = DailyAllowance(limit: 15)
        let now = date(2027, 10, 5)
        for left in stride(from: 3, through: 1, by: -1) {
            let access = policy.onDeviceAccess(pass: nil, allowance: allowance, now: now)
            XCTAssertEqual(access, .freeTries(left: left))
            policy.countFreeAnswer(&allowance, access: access, now: now)
        }
        XCTAssertEqual(policy.onDeviceAccess(pass: nil, allowance: allowance, now: now), .locked)
        // The next day starts again.
        XCTAssertEqual(policy.onDeviceAccess(pass: nil, allowance: allowance, now: date(2027, 10, 6)), .freeTries(left: 3))
    }

    func testActivePassOpensExpiredPassDoesNot() {
        let policy = AccessPolicy(phase: .schoolYearPass)
        let pass = SchoolYearPass.twelveMonths(from: date(2027, 3, 10))
        XCTAssertEqual(policy.onDeviceAccess(pass: pass, allowance: DailyAllowance(), now: date(2028, 3, 9)), .open)
        XCTAssertEqual(policy.onDeviceAccess(pass: pass, allowance: DailyAllowance(), now: date(2028, 3, 11)),
                       .freeTries(left: 3))
    }

    func testOnDeviceAnswersCanStayFreeInThePassPhase() {
        let policy = AccessPolicy(phase: .schoolYearPass, passCoversOnDeviceAnswers: false)
        XCTAssertEqual(policy.onDeviceAccess(pass: nil, allowance: DailyAllowance(), now: date(2027, 10, 5)), .open)
    }

    func testPassRunsTwelveMonths() {
        let pass = SchoolYearPass.twelveMonths(from: date(2027, 3, 10))
        XCTAssertEqual(pass.expires, date(2028, 3, 10))
        XCTAssertTrue(pass.isActive(at: date(2028, 3, 10, 11)))
        XCTAssertFalse(pass.isActive(at: date(2028, 3, 10, 13)))
    }

    func testEarlyRenewalLosesNoMonths() {
        // Bought again a month before the first ran out: the second year starts when the first ends.
        let pass = SchoolYearPass.from(purchases: [date(2028, 8, 1), date(2027, 9, 1)])
        XCTAssertEqual(pass?.expires, date(2029, 9, 1))
        XCTAssertEqual(pass?.purchased, date(2028, 8, 1))
        // After a gap the new pass simply runs 12 months from its purchase.
        XCTAssertEqual(SchoolYearPass.from(purchases: [date(2027, 1, 1), date(2029, 1, 1)])?.expires, date(2030, 1, 1))
        XCTAssertNil(SchoolYearPass.from(purchases: []))
    }

    // MARK: Who answers

    func testAppleModelIsTheDefaultWhereItRuns() {
        XCTAssertTrue(AppData().answersWithAppleModel)
        let mode = AnswerMode.resolve(wantsModel: AppData().answersWithAppleModel, availability: .available, access: .open)
        XCTAssertEqual(mode, .appleModel(freeLeft: nil))
        XCTAssertTrue(mode.usesModel)
        XCTAssertTrue(mode.notice(notesCount: 4).contains("Apple Intelligence antwortet aus deinen 4 Dateien"))
    }

    func testFilesWithoutTheSettingGetTheDefaultAndAChoiceSticks() throws {
        let old = #"{"subjects":[],"deadlines":[],"notes":[],"messages":[]}"#
        XCTAssertTrue(try AppData.decode(Data(old.utf8)).answersWithAppleModel)
        var data = AppData()
        data.answersWithAppleModel = false
        let back = try AppData.decode(JSONEncoder().encode(data))
        XCTAssertFalse(back.answersWithAppleModel)
    }

    func testOlderDevicesGetTheSearchWithAReasonAndNoSwitch() {
        for reason in [ModelAvailability.deviceNotEligible, .systemTooOld, .notInThisBuild] {
            for wants in [true, false] {
                let mode = AnswerMode.resolve(wantsModel: wants, availability: reason, access: .open)
                XCTAssertEqual(mode, .search(because: reason))
                XCTAssertFalse(mode.usesModel)
                let text = mode.notice(notesCount: 3)
                XCTAssertTrue(text.hasPrefix("Antworten kommen aus der Suche in deinen 3 Dateien und Terminen, ohne KI."), text)
                XCTAssertTrue(text.hasSuffix(reason.shortReason), text)
                XCTAssertFalse(text.contains("Vorschau"), text)
            }
        }
        XCTAssertTrue(AnswerMode.search(because: .deviceNotEligible).notice(notesCount: 0).contains("15 Pro"))
    }

    func testTemporaryProblemsExplainAndKeepTheSwitch() {
        for reason in [ModelAvailability.appleIntelligenceOff, .modelNotReady, .languageNotSupported, .unknown] {
            let mode = AnswerMode.resolve(wantsModel: true, availability: reason, access: .open)
            XCTAssertEqual(mode, .search(because: reason))
                XCTAssertEqual(mode.notice(notesCount: 2), reason.explanation)
            XCTAssertTrue(reason.explanation.contains("antwortet die Suche"), reason.explanation)
        }
    }

    func testAStrongModelComesBeforeEverythingElse() {
        let mode = AnswerMode.resolve(wantsModel: false, availability: .systemTooOld, access: .open, cloud: .claude)
        XCTAssertEqual(mode, .cloud(.claude))
        XCTAssertTrue(mode.usesModel)
        XCTAssertTrue(mode.notice(notesCount: 4).contains("Anthropic (USA)"))
        let used = AnswerMode.resolve(wantsModel: true, availability: .available, access: .open, cloud: .mistral, cloudUsedUp: true)
        XCTAssertFalse(used.usesModel)
        XCTAssertTrue(used.notice(notesCount: 4).contains("Monatslimit"))
    }

    func testSwitchedOffByTheStudent() {
        let mode = AnswerMode.resolve(wantsModel: false, availability: .available, access: .open)
        XCTAssertEqual(mode, .searchByChoice)
        XCTAssertTrue(mode.notice(notesCount: 0).contains("Noch keine Dateien"))
    }

    func testPassPhaseModes() {
        XCTAssertEqual(AnswerMode.resolve(wantsModel: true, availability: .available, access: .freeTries(left: 2)),
                       .appleModel(freeLeft: 2))
        XCTAssertTrue(AnswerMode.appleModel(freeLeft: 2).notice(notesCount: 1).hasSuffix("Heute noch 2 KI-Antworten frei."))
        XCTAssertTrue(AnswerMode.appleModel(freeLeft: 1).notice(notesCount: 1).hasSuffix("Heute noch 1 KI-Antwort frei."))
        let locked = AnswerMode.resolve(wantsModel: true, availability: .available, access: .locked)
        XCTAssertEqual(locked, .searchWithoutPass)
        XCTAssertFalse(locked.usesModel)
    }

    // MARK: No price while launching free

    static let priceWords = #"€|\bEUR\b|\bEuro\b|Preis|\bkaufen\b|\bKauf\b|\bAbo\b|Abonnement|\bPass\b|kostenlos|gratis|Premium|\bPlus\b"#

    func testChatNoticesNameNoPrice() {
        let modes: [AnswerMode] = [.appleModel(freeLeft: nil), .appleModel(freeLeft: 2), .searchByChoice, .searchWithoutPass]
            + [ModelAvailability.available, .notInThisBuild, .systemTooOld, .deviceNotEligible, .appleIntelligenceOff,
               .modelNotReady, .languageNotSupported, .unknown].map { AnswerMode.search(because: $0) }
        for mode in modes {
            for n in [0, 3] {
                let text = mode.notice(notesCount: n)
                XCTAssertNil(text.range(of: Self.priceWords, options: .regularExpression), text)
            }
        }
    }

    /// While `AccessPolicy.current` launches free, no text in the app or the widget may name a price, a pass, a
    /// subscription or "kostenlos" (which would read as a promise). Reads the Swift sources next to the core package.
    func testAppTextsNameNoPriceWhileLaunchingFree() throws {
        guard !AccessPolicy.current.showsPrice else { return }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var checked = 0
        for folder in ["App", "Widget"] {
            let dir = root.appendingPathComponent(folder)
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                continue
            }
            for file in files where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                checked += 1
                for literal in Self.stringLiterals(source) {
                    XCTAssertNil(literal.range(of: Self.priceWords, options: .regularExpression),
                                 "\(file.lastPathComponent): \(literal)")
                }
            }
        }
        if checked == 0 { throw XCTSkip("App sources not found next to the core package") }
    }

    static func stringLiterals(_ source: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #""(?:[^"\\\n]|\\.)*""#) else { return [] }
        let ns = source as NSString
        return re.matches(in: source, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    func testTheGuardFindsAPrice() {
        let literals = Self.stringLiterals(#"Text("Fächer Plus für 9,99 €") ; let x = "Termine""#)
        XCTAssertEqual(literals.count, 2)
        XCTAssertNotNil(literals[0].range(of: Self.priceWords, options: .regularExpression))
        XCTAssertNil(literals[1].range(of: Self.priceWords, options: .regularExpression))
    }
}
