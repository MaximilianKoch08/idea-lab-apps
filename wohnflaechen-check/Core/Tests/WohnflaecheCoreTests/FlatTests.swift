import XCTest
@testable import WohnflaecheCore

final class FlatTests: XCTestCase {
    func manualFlat(area: Double, contract: Double?) -> Flat {
        Flat(name: "Test", contractArea: contract,
             rooms: [Room(name: "Raum", kind: .wohnraum, shape: .rectangles([RectPiece(length: area, width: 1)]))])
    }

    func testSampleFlatNumbers() {
        let r = WoFlV.evaluate(SampleData.flat())
        XCTAssertEqual(r.rooms.map(\.counted), [26.07, 15.84, 10.88, 6.24, 8.1, 1.26])
        XCTAssertEqual(r.total, 68.39)
        XCTAssertEqual(r.tolerance, 1.21)
        XCTAssertEqual(r.low, 67.18)
        XCTAssertEqual(r.high, 69.6)
        XCTAssertEqual(r.difference, -9.61)
        XCTAssertEqual(r.percent!, -12.32, accuracy: 0.01)
        XCTAssertEqual(r.verdict, .moreThanTenPercentSmaller)
        XCTAssertTrue(r.verdict.isWarning)
    }

    func testSampleWohnzimmerBreakdown() {
        let room = SampleData.flat().rooms[0]
        let r = WoFlV.evaluate(room)
        XCTAssertEqual(r.grossArea, 26.01, accuracy: 1e-9)
        XCTAssertEqual(r.deducted, 0.24, accuracy: 1e-9) // the 0.09 m² pillar stays in
        XCTAssertEqual(r.nichesAdded, 0.30, accuracy: 1e-9)
        XCTAssertEqual(r.lines.map(\.label), ["Grundfläche", "Schornstein", "Pfeiler oder Säule", "Fensternische"])
        XCTAssertEqual(r.lines.map(\.applied), [true, true, false, true])
    }

    func testNoContract() {
        XCTAssertEqual(WoFlV.evaluate(manualFlat(area: 50, contract: nil)).verdict, .noContract)
        XCTAssertEqual(WoFlV.evaluate(manualFlat(area: 50, contract: 0)).verdict, .noContract)
        XCTAssertNil(WoFlV.evaluate(manualFlat(area: 50, contract: nil)).difference)
    }

    func testWithinMeasurementError() {
        // 50 m² by hand: ±0.50 m². Contract 50.4 lies inside 49.50 … 50.50.
        let r = WoFlV.evaluate(manualFlat(area: 50, contract: 50.4))
        XCTAssertEqual(r.verdict, .withinMeasurementError)
        XCTAssertFalse(r.verdict.isWarning)
    }

    func testSmallerAndLargerWithinTen() {
        XCTAssertEqual(WoFlV.evaluate(manualFlat(area: 50, contract: 53)).verdict, .smallerWithinTenPercent)
        XCTAssertEqual(WoFlV.evaluate(manualFlat(area: 50, contract: 47)).verdict, .largerWithinTenPercent)
        XCTAssertEqual(WoFlV.evaluate(manualFlat(area: 50, contract: 44)).verdict, .moreThanTenPercentLarger)
    }

    func testTenPercentLine() {
        // 50 ± 0.5 against 56: −10.7 % measured, but the top of the range (50.5) is only −9.8 %.
        XCTAssertEqual(WoFlV.evaluate(manualFlat(area: 50, contract: 56)).verdict, .nearTenPercentLine)
        // Clearly beyond: 50.5 against 57 is −11.4 %.
        XCTAssertEqual(WoFlV.evaluate(manualFlat(area: 50, contract: 57)).verdict, .moreThanTenPercentSmaller)
        // Exactly 10 % with no error is not "more than 10 %".
        XCTAssertEqual(WoFlV.verdict(total: 45, low: 45, high: 45, contract: 50), .smallerWithinTenPercent)
        // Low end crossing the line from above still counts as "near".
        XCTAssertEqual(WoFlV.verdict(total: 45.2, low: 44.7, high: 45.7, contract: 50), .nearTenPercentLine)
    }

    func testVerdictTextsMentionTheNumbers() {
        let r = WoFlV.evaluate(SampleData.flat())
        let text = r.verdict.explanation(r)
        XCTAssertTrue(text.contains("9,61 m²"), text)
        XCTAssertTrue(text.contains("12,3 %"), text)
        XCTAssertTrue(text.contains("VIII ZR 295/03"))
        XCTAssertTrue(text.contains("VIII ZR 266/14"))
        for v in [Verdict.noContract, .withinMeasurementError, .smallerWithinTenPercent, .largerWithinTenPercent,
                  .nearTenPercentLine, .moreThanTenPercentSmaller, .moreThanTenPercentLarger] {
            XCTAssertFalse(v.title.isEmpty)
            XCTAssertFalse(v.explanation(r).isEmpty)
        }
    }

    func testEmptyFlat() {
        let r = WoFlV.evaluate(Flat(name: "Leer", contractArea: 60))
        XCTAssertEqual(r.total, 0)
        XCTAssertEqual(r.verdict, .moreThanTenPercentSmaller)
    }
}

final class FormatTests: XCTestCase {
    func testNumbers() {
        XCTAssertEqual(Format.area(71.3), "71,30 m²")
        XCTAssertEqual(Format.area(0), "0,00 m²")
        XCTAssertEqual(Format.area(-0.001), "0,00 m²")
        XCTAssertEqual(Format.area(1234.5), "1.234,50 m²")
        XCTAssertEqual(Format.signedArea(-9.61), "\u{2212}9,61 m²")
        XCTAssertEqual(Format.signedArea(1.2), "+1,20 m²")
        XCTAssertEqual(Format.percent(-12.3205), "\u{2212}12,3 %")
        XCTAssertEqual(Format.signedPercent(4.04), "+4,0 %")
        XCTAssertEqual(Format.share(0.25), "25 %")
        XCTAssertEqual(Format.share(1), "100 %")
        XCTAssertEqual(Format.length(4.8), "4,80 m")
    }

    func testParse() {
        XCTAssertEqual(Format.parse("78"), 78)
        XCTAssertEqual(Format.parse("78,5"), 78.5)
        XCTAssertEqual(Format.parse("78.5"), 78.5)
        XCTAssertEqual(Format.parse(" 4,80 m "), 4.8)
        XCTAssertEqual(Format.parse("78 m²"), 78)
        XCTAssertEqual(Format.parse("1.234,5"), 1234.5)
        XCTAssertNil(Format.parse(""))
        XCTAssertNil(Format.parse("abc"))
    }

    func testDate() {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 3; c.hour = 23; c.minute = 30
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        XCTAssertEqual(Format.date(cal.date(from: c)!), "03.12.2026")
    }
}

final class ReportTests: XCTestCase {
    func testReportForSample() {
        let flat = SampleData.flat()
        let rep = ReportBuilder.make(flat, now: Date(timeIntervalSince1970: 1_797_000_000))
        XCTAssertEqual(rep.totalValue, "68,39 m²")
        XCTAssertEqual(rep.contractLine, "Laut Mietvertrag: 78,00 m²")
        XCTAssertEqual(rep.deviationLine, "Abweichung: \u{2212}9,61 m² (\u{2212}12,3 %)")
        XCTAssertTrue(rep.rangeLine.contains("67,18 bis 69,60 m²"))
        XCTAssertTrue(rep.isWarning)
        XCTAssertEqual(rep.verdictTitle, "Mehr als 10 % weniger als im Vertrag")
        // Overview + one section per room + assumptions.
        XCTAssertEqual(rep.sections.count, 1 + flat.rooms.count + 1)
        let overview = rep.sections[0]
        XCTAssertEqual(overview.rows.count, flat.rooms.count + 1)
        XCTAssertEqual(overview.rows.last?.value, "68,39 m²")
        XCTAssertEqual(overview.rows[5].share, "25 %")
        let bedroom = rep.sections[2]
        XCTAssertEqual(bedroom.title, "Schlafzimmer (Dachschräge)")
        XCTAssertEqual(bedroom.rows.last?.value, "15,84 m²")
        XCTAssertEqual(bedroom.rows.last?.share, "79 %")
        XCTAssertNotNil(bedroom.shape)
        XCTAssertEqual(bedroom.slopes.count, 1)
        XCTAssertTrue(rep.disclaimer.hasPrefix("Keine Rechtsberatung"))
    }

    func testReportWithoutContract() {
        var flat = SampleData.flat()
        flat.contractArea = nil
        let rep = ReportBuilder.make(flat, now: Date())
        XCTAssertNil(rep.contractLine)
        XCTAssertNil(rep.deviationLine)
        XCTAssertFalse(rep.isWarning)
    }

    func testFileName() {
        XCTAssertEqual(ReportBuilder.fileName(for: SampleData.flat()), "Wohnflaeche-Dachgeschoss-Lindenstrasse.pdf")
        XCTAssertEqual(ReportBuilder.fileName(for: Flat(name: "  ")), "Wohnflaeche.pdf")
        XCTAssertEqual(ReportBuilder.fileName(for: Flat(name: "Whg. 3 / links")), "Wohnflaeche-Whg-3-links.pdf")
    }
}

final class StorageTests: XCTestCase {
    func testRoundTrip() throws {
        let data = AppData(flats: [SampleData.flat(now: Date(timeIntervalSince1970: 0))])
        let back = AppData.decode(try data.encoded())
        XCTAssertEqual(back, data)
    }

    func testDamagedFileGivesEmptyData() {
        XCTAssertEqual(AppData.decode(Data("{\"flats\": [ {\"oops\"".utf8)), AppData())
        XCTAssertEqual(AppData.decode(Data()), AppData())
        XCTAssertEqual(AppData.decode(Data("[]".utf8)).flats.count, 0)
    }
}
