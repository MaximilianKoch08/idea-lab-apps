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
        XCTAssertEqual(rep.rangeLine, "Spanne: 67,18 bis 69,60\u{00A0}m² (±1,21\u{00A0}m²)")
        XCTAssertEqual(rep.measuredLine, "Aufmaß vom \(Format.date(Date(timeIntervalSince1970: 1_797_000_000)))")
        XCTAssertTrue(rep.signatureLine.hasPrefix("Gemessen von: ___"))
        XCTAssertEqual(rep.rentLine, "Kaltmiete laut Vertrag: 590,00 € im Monat")
        XCTAssertEqual(rep.moneyLine?.hasPrefix(
            "Möglicherweise zu viel gezahlte Kaltmiete: mindestens 63,54 € im Monat, bis zu 2.287 € für die letzten drei Jahre"), true)
        XCTAssertEqual(rep.moneyLine?.contains("keine Rechtsberatung"), true)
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
        XCTAssertEqual(bedroom.method, "Gemessen: LiDAR-Scan mit RoomPlan")
        XCTAssertEqual(bedroom.walls.map(\.label), ["Wand a", "Wand b", "Wand c", "Wand d"])
        XCTAssertEqual(bedroom.walls.map(\.value), ["4,80 m", "4,20 m", "4,80 m", "4,20 m"])
        XCTAssertEqual(bedroom.measurements.map(\.label), ["Raumhöhe", "Dachschräge: Wandlänge",
                                                          "Dachschräge: Tiefe unter 2 m Höhe", "Dachschräge: davon unter 1 m Höhe"])
        XCTAssertEqual(bedroom.measurements.map(\.value), ["2,45 m", "4,80 m", "1,30 m", "0,50 m"])
        // Living room: L-shape with six walls a–f.
        XCTAssertEqual(rep.sections[1].walls.count, 6)
        XCTAssertEqual(rep.sections[1].walls.last?.label, "Wand f")
        // Corridor: two hand-measured rectangles.
        let flur = rep.sections[5]
        XCTAssertEqual(flur.title, "Flur")
        XCTAssertEqual(flur.method, "Gemessen: von Hand")
        XCTAssertEqual(flur.walls.map(\.label), ["a: Länge 1", "b: Breite 1", "c: Länge 2", "d: Breite 2"])
        XCTAssertEqual(flur.walls.map(\.value), ["4,80 m", "1,25 m", "1,40 m", "1,50 m"])
        XCTAssertTrue(rep.disclaimer.hasPrefix("Keine Rechtsberatung"))
    }

    func testReportWithoutContract() {
        var flat = SampleData.flat()
        flat.contractArea = nil
        let rep = ReportBuilder.make(flat, now: Date())
        XCTAssertNil(rep.contractLine)
        XCTAssertNil(rep.deviationLine)
        XCTAssertNil(rep.moneyLine)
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
        let back = try AppData.decode(try data.encoded())
        XCTAssertEqual(back, data)
        XCTAssertEqual(back.flats[0].coldRent, 590)
    }

    func testDamagedFileThrows() {
        XCTAssertThrowsError(try AppData.decode(Data("{\"flats\": [ {\"oops\"".utf8)))
        XCTAssertThrowsError(try AppData.decode(Data()))
        XCTAssertThrowsError(try AppData.decode(Data("[]".utf8)))
    }

    func testEmptyObjectGivesEmptyData() throws {
        XCTAssertEqual(try AppData.decode(Data("{}".utf8)), AppData())
    }

    /// A file written by version 1 (no coldRent) with a room that lacks the optional lists still loads.
    func testOldFileWithoutNewFieldsDecodes() throws {
        let json = """
        {"version": 1, "flats": [{
            "id": "6F1A2B3C-0000-4000-8000-000000000001",
            "name": "Altbau",
            "contractArea": 60,
            "createdAt": 0,
            "rooms": [
                {"id": "6F1A2B3C-0000-4000-8000-000000000002", "name": "Küche", "kind": "kueche",
                 "shape": {"rectangles": {"_0": [{"id": "6F1A2B3C-0000-4000-8000-000000000003", "length": 3, "width": 2.5}]}}},
                {"name": "Bad", "kind": "bad", "source": "scan", "ceilingHeight": 2.4,
                 "shape": {"polygon": {"_0": [{"x": 0, "y": 0}, {"x": 2, "y": 0}, {"x": 2, "y": 2}, {"x": 0, "y": 2}]}},
                 "deductions": [{"kind": "schornstein", "area": 0.3}]}
            ]
        }]}
        """
        let data = try AppData.decode(Data(json.utf8))
        XCTAssertEqual(data.flats.count, 1)
        let flat = data.flats[0]
        XCTAssertEqual(flat.name, "Altbau")
        XCTAssertEqual(flat.address, "")
        XCTAssertEqual(flat.contractArea, 60)
        XCTAssertNil(flat.coldRent)
        XCTAssertEqual(flat.rooms.count, 2)
        XCTAssertEqual(flat.rooms[0].source, .manual)
        XCTAssertNil(flat.rooms[0].ceilingHeight)
        XCTAssertEqual(flat.rooms[0].slopes, [])
        XCTAssertEqual(flat.rooms[0].niches, [])
        XCTAssertFalse(flat.rooms[0].highQualityOutdoor)
        XCTAssertEqual(flat.rooms[0].shape.area, 7.5, accuracy: 1e-9)
        XCTAssertEqual(flat.rooms[1].source, .scan)
        XCTAssertEqual(flat.rooms[1].deductions.first?.steps, 0)
        XCTAssertNil(flat.rooms[1].deductions.first?.height)
        XCTAssertEqual(WoFlV.evaluate(flat).total, 7.5 + 4 - 0.3, accuracy: 1e-9)
        // Saving again keeps everything and adds nothing unexpected.
        XCTAssertEqual(try AppData.decode(try data.encoded()), data)
    }

    func testRoomWithoutShapeThrows() {
        let json = #"{"flats": [{"name": "X", "rooms": [{"name": "R", "kind": "bad"}]}]}"#
        XCTAssertThrowsError(try AppData.decode(Data(json.utf8)))
    }
}

final class OverpaymentTests: XCTestCase {
    func testSampleFlat() throws {
        // 590 € × (78 − 69,60) / 78 = 63,538… → 63,54 €; with 68,39 m²: 590 × 9,61 / 78 = 72,69 €.
        let r = WoFlV.evaluate(SampleData.flat())
        let o = try XCTUnwrap(r.overpayment)
        XCTAssertEqual(o.coldRent, 590)
        XCTAssertEqual(o.monthlyConservative, 63.54)
        XCTAssertEqual(o.monthlyMeasured, 72.69)
        XCTAssertEqual(o.threeYearsConservative, 2287.44)
        XCTAssertEqual(o.monthlyText, "mindestens 63,54 € im Monat")
        XCTAssertEqual(o.threeYearsText, "bis zu 2.287 € für die letzten drei Jahre")
        XCTAssertEqual(o.sentence, "Möglicherweise zu viel gezahlte Kaltmiete: mindestens 63,54 € im Monat, bis zu 2.287 € "
            + "für die letzten drei Jahre. Ob und wie viel du zurückfordern kannst, hängt von Vertrag und Verjährung ab – "
            + "keine Rechtsberatung.")
    }

    func testHandMeasured() throws {
        // 70 m² by hand (±0,70): top of range 70,70 against 80 m² is −11,6 %. 600 × 9,30 / 80 = 69,75 €.
        var flat = Flat(name: "T", contractArea: 80, coldRent: 600,
                        rooms: [Room(name: "R", kind: .wohnraum, shape: .rectangles([RectPiece(length: 10, width: 7)]))])
        var o = try XCTUnwrap(WoFlV.evaluate(flat).overpayment)
        XCTAssertEqual(o.monthlyConservative, 69.75)
        XCTAssertEqual(o.monthlyMeasured, 75)
        XCTAssertEqual(o.threeYearsConservative, 2511)
        flat.coldRent = 412.5
        o = try XCTUnwrap(WoFlV.evaluate(flat).overpayment)
        // 412,5 × 9,3 / 80 = 47,953… → 47,95 €; × 36 = 1.726,20 €.
        XCTAssertEqual(o.monthlyConservative, 47.95)
        XCTAssertEqual(o.threeYearsConservative, 1726.2)
    }

    func testNothingWithoutRentOrBelowTheLine() {
        var flat = SampleData.flat()
        flat.coldRent = nil
        XCTAssertNil(WoFlV.evaluate(flat).overpayment)
        flat.coldRent = 0
        XCTAssertNil(WoFlV.evaluate(flat).overpayment)
        // Near the line (50 ± 0,5 against 56): no figure.
        let near = Flat(name: "T", contractArea: 56, coldRent: 500,
                        rooms: [Room(name: "R", kind: .wohnraum, shape: .rectangles([RectPiece(length: 50, width: 1)]))])
        XCTAssertEqual(WoFlV.evaluate(near).verdict, .nearTenPercentLine)
        XCTAssertNil(WoFlV.evaluate(near).overpayment)
        // Smaller within 10 %: no figure.
        let small = Flat(name: "T", contractArea: 53, coldRent: 500,
                         rooms: [Room(name: "R", kind: .wohnraum, shape: .rectangles([RectPiece(length: 50, width: 1)]))])
        XCTAssertNil(WoFlV.evaluate(small).overpayment)
        // No contract: no figure.
        XCTAssertNil(WoFlV.evaluate(Flat(name: "T", coldRent: 500)).overpayment)
    }
}

final class WordingTests: XCTestCase {
    func testRectangleConversionNote() {
        let l = [Point(0, 0), Point(6, 0), Point(6, 3.4), Point(5.1, 3.4), Point(5.1, 4.5), Point(0, 4.5)]
        XCTAssertEqual(Wording.rectangleConversion(from: l),
                       "Als Rechteck 6,00 × 4,50 m = 27,00 m² statt 26,01 m² (+0,99 m²). Danach Länge und Breite von Hand anpassen.")
    }

    func testLowScannedHeight() {
        XCTAssertNil(Wording.lowScannedHeight(2.0))
        XCTAssertNil(Wording.lowScannedHeight(2.45))
        XCTAssertEqual(Wording.lowScannedHeight(1.85),
                       "Vom Scan: 1,85 m. Bitte nachmessen – unter 2 m zählt der Raum nur zur Hälfte.")
        XCTAssertEqual(Wording.lowScannedHeight(0.9),
                       "Vom Scan: 0,90 m. Bitte nachmessen – unter 1 m zählt der Raum gar nicht.")
    }
}
