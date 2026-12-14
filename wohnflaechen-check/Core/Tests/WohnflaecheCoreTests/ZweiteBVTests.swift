import XCTest
@testable import WohnflaecheCore

/// II. Berechnungsverordnung (§§ 42–44), the second method for contracts signed before 2004.
final class ZweiteBVTests: XCTestCase {
    func rect(_ l: Double, _ w: Double, kind: RoomKind, highQuality: Bool = false) -> Room {
        Room(name: kind.label, kind: kind, shape: .rectangles([RectPiece(length: l, width: w)]), highQualityOutdoor: highQuality)
    }

    func testBalconyCountsHalfUnderZweiteBV() {
        let b = rect(4, 2, kind: .balkon)
        XCTAssertEqual(WoFlV.evaluate(b).counted, 2)
        XCTAssertEqual(WoFlV.evaluate(b, method: .zweiteBV).counted, 4)
        // "hochwertig" changes nothing under the II. BV: half either way.
        XCTAssertEqual(WoFlV.evaluate(rect(4, 2, kind: .terrasse, highQuality: true), method: .zweiteBV).counted, 4)
        XCTAssertEqual(WoFlV.evaluate(b, method: .zweiteBV).lines.last?.detail, "zur Hälfte (II. BV)")
    }

    func testHeatedWintergartenCountsHalfUnderZweiteBV() {
        let w = rect(3, 3, kind: .wintergartenBeheizt)
        XCTAssertEqual(WoFlV.evaluate(w).counted, 9)
        XCTAssertEqual(WoFlV.evaluate(w, method: .zweiteBV).counted, 4.5)
        XCTAssertEqual(WoFlV.evaluate(rect(3, 3, kind: .wintergartenUnbeheizt), method: .zweiteBV).counted, 4.5)
    }

    func testInsideRoomsAndZubehoerUnchanged() {
        for kind in RoomKind.allCases where kind.group == .innen || kind.group == .zubehoer {
            let r = rect(4, 3, kind: kind)
            XCTAssertEqual(WoFlV.evaluate(r).counted, WoFlV.evaluate(r, method: .zweiteBV).counted, kind.label)
        }
    }

    func testPillarMustRunFullRoomHeight() {
        let pillar = Deduction(kind: .pfeiler, area: 0.2, height: 1.80)
        // WoFlV: higher than 1,50 m is enough.
        XCTAssertNil(WoFlV.reasonNotDeducted(pillar))
        // II. BV: only floor to ceiling.
        XCTAssertEqual(WoFlV.reasonNotDeducted(pillar, method: .zweiteBV, roomHeight: 2.50), "nicht raumhoch, zählt mit (II. BV)")
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .pfeiler, area: 0.2, height: 2.47), method: .zweiteBV, roomHeight: 2.50))
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .pfeiler, area: 0.2), method: .zweiteBV, roomHeight: 2.50))
        // Unknown room height: a normal ceiling, checked against 2 m.
        XCTAssertNotNil(WoFlV.reasonNotDeducted(pillar, method: .zweiteBV))
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .pfeiler, area: 0.2, height: 2.10), method: .zweiteBV))
        // Small ones never, in either method.
        XCTAssertNotNil(WoFlV.reasonNotDeducted(Deduction(kind: .schornstein, area: 0.09), method: .zweiteBV))
        // Stairs: same rule.
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .treppe, area: 2, steps: 4), method: .zweiteBV))
    }

    func testRoomWithPillarDiffers() {
        var r = rect(5, 4, kind: .wohnraum)
        r.ceilingHeight = 2.50
        r.deductions = [Deduction(kind: .pfeiler, area: 0.30, height: 1.80)]
        XCTAssertEqual(WoFlV.evaluate(r).counted, 19.70)
        XCTAssertEqual(WoFlV.evaluate(r, method: .zweiteBV).counted, 20)
    }

    func testSampleFlatUnderBothMethods() {
        var flat = SampleData.flat(now: Date(timeIntervalSince1970: 0))
        let w = WoFlV.evaluate(flat)
        XCTAssertEqual(w.method, .woflv)
        XCTAssertEqual(w.total, 68.39, accuracy: 1e-9)
        // Balcony 3,60 × 1,40 = 5,04 m²: a quarter (1,26) vs half (2,52).
        XCTAssertEqual(w.otherMethodTotal, 69.65, accuracy: 1e-9)
        XCTAssertEqual(w.verdict, .moreThanTenPercentSmaller)

        flat.method = .zweiteBV
        let b = WoFlV.evaluate(flat)
        XCTAssertEqual(b.method, .zweiteBV)
        XCTAssertEqual(b.total, 69.65, accuracy: 1e-9)
        XCTAssertEqual(b.otherMethodTotal, 68.39, accuracy: 1e-9)
        // Under the II. BV the top of the range is within 10 % of 78 m²: no longer clear.
        XCTAssertEqual(b.verdict, .nearTenPercentLine)
        XCTAssertNil(b.overpayment)
    }

    func testOtherMethodLine() {
        var flat = SampleData.flat(now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(Wording.otherMethodLine(WoFlV.evaluate(flat)),
                       "Nach II. BV: 69,65 m² (+1,26 m²) – oft bei Mietverträgen bis 2003.")
        flat.method = .zweiteBV
        XCTAssertEqual(Wording.otherMethodLine(WoFlV.evaluate(flat)),
                       "Nach WoFlV: 68,39 m² (−1,26 m²) – für Verträge ab 2004.")
        // No balcony, no difference: no line.
        flat.rooms.removeLast()
        XCTAssertNil(Wording.otherMethodLine(WoFlV.evaluate(flat)))
    }

    func testMethodIsStoredAndOldFilesDefaultToWoFlV() throws {
        var flat = SampleData.flat(now: Date(timeIntervalSince1970: 0))
        flat.method = .zweiteBV
        let data = try AppData(flats: [flat]).encoded()
        XCTAssertEqual(try AppData.decode(data).flats.first?.method, .zweiteBV)

        let old = #"{"version":1,"flats":[{"name":"Alt","rooms":[]}]}"#.data(using: .utf8)!
        XCTAssertEqual(try AppData.decode(old).flats.first?.method, .woflv)
        let unknown = #"{"version":1,"flats":[{"name":"Neu","method":"din277","rooms":[]}]}"#.data(using: .utf8)!
        XCTAssertEqual(try AppData.decode(unknown).flats.first?.method, .woflv)
    }

    func testReportNamesTheMethod() {
        var flat = SampleData.flat(now: Date(timeIntervalSince1970: 0))
        flat.method = .zweiteBV
        let report = ReportBuilder.make(flat, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(report.title, "Wohnflächenberechnung nach II. BV")
        XCTAssertTrue(report.disclaimer.contains("Zweiten Berechnungsverordnung"))
        let rules = report.sections.first { $0.title == "So wurde gerechnet" }
        XCTAssertEqual(rules?.paragraphs.first, "Zum Vergleich: Nach WoFlV: 68,39 m² (−1,26 m²) – für Verträge ab 2004.")
        XCTAssertTrue(rules?.paragraphs[1].contains("§§ 42 bis 44") ?? false)
        XCTAssertTrue(report.sections.first?.rows.last?.label == "Wohnfläche nach II. BV")
    }
}
