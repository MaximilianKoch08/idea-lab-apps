import XCTest
@testable import WohnflaecheCore

final class CalculatorTests: XCTestCase {
    func room(_ l: Double, _ w: Double, kind: RoomKind = .wohnraum, source: MeasureSource = .manual) -> Room {
        Room(name: "Raum", kind: kind, shape: .rectangles([RectPiece(length: l, width: w)]), source: source)
    }

    func testPlainRoomCountsFully() {
        let r = WoFlV.evaluate(room(4, 3))
        XCTAssertEqual(r.counted, 12)
        XCTAssertEqual(r.share, 1, accuracy: 1e-9)
        XCTAssertEqual(r.lines.count, 1)
    }

    func testHeightFactorBoundaries() {
        XCTAssertEqual(WoFlV.heightFactor(nil), 1)
        XCTAssertEqual(WoFlV.heightFactor(2.0), 1)
        XCTAssertEqual(WoFlV.heightFactor(1.99), 0.5)
        XCTAssertEqual(WoFlV.heightFactor(1.0), 0.5)
        XCTAssertEqual(WoFlV.heightFactor(0.99), 0)
    }

    func testLowRoomCountsHalf() {
        var r = room(3, 2)
        r.ceilingHeight = 1.8
        XCTAssertEqual(WoFlV.evaluate(r).counted, 3)
        r.ceilingHeight = 0.9
        XCTAssertEqual(WoFlV.evaluate(r).counted, 0)
    }

    func testSlopedCeiling() {
        // 4.80 × 4.20 under a slope along the 4.80 m wall: 1.30 m deep under 2 m, 0.50 m of that under 1 m.
        var r = room(4.8, 4.2)
        r.slopes = [Slope(wallLength: 4.8, depthUnder2m: 1.3, depthUnder1m: 0.5)]
        let res = WoFlV.evaluate(r)
        XCTAssertEqual(res.areaUnder1m, 2.4, accuracy: 1e-9)
        XCTAssertEqual(res.areaBetween1and2m, 3.84, accuracy: 1e-9)
        // 20.16 − 2.40 − 3.84 = 13.92 fully, + 3.84 / 2.
        XCTAssertEqual(res.counted, 15.84)
        let lineSum = res.lines.reduce(0) { $0 + $1.amount }
        XCTAssertEqual(lineSum, 15.84, accuracy: 1e-9)
    }

    func testSlopeWithWrongOrderIsClamped() {
        let s = Slope(wallLength: 4, depthUnder2m: 0.5, depthUnder1m: 1.0)
        XCTAssertEqual(s.areaUnder1m, 2, accuracy: 1e-9)
        XCTAssertEqual(s.areaBetween1and2m, 0, accuracy: 1e-9)
    }

    func testSlopeCannotExceedFloor() {
        var r = room(2, 2)
        r.slopes = [Slope(wallLength: 10, depthUnder2m: 10, depthUnder1m: 1)]
        let res = WoFlV.evaluate(r)
        XCTAssertLessThanOrEqual(res.areaUnder1m + res.areaBetween1and2m, 4 + 1e-9)
        XCTAssertGreaterThanOrEqual(res.counted, 0)
    }

    func testSlopeInLowRoomNeverCountsMoreThanTheRoom() {
        var r = room(4, 4)
        r.ceilingHeight = 1.5
        r.slopes = [Slope(wallLength: 4, depthUnder2m: 1, depthUnder1m: 0)]
        // Everything is between 1 and 2 m: 16 × 0.5.
        XCTAssertEqual(WoFlV.evaluate(r).counted, 8)
    }

    func testChimneyAndPillarRules() {
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .schornstein, area: 0.24)))
        XCTAssertNotNil(WoFlV.reasonNotDeducted(Deduction(kind: .pfeiler, area: 0.09)))
        XCTAssertNotNil(WoFlV.reasonNotDeducted(Deduction(kind: .pfeiler, area: 0.10)))
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .pfeiler, area: 0.11, height: 2.4)))
        XCTAssertNotNil(WoFlV.reasonNotDeducted(Deduction(kind: .vormauerung, area: 0.5, height: 1.5)))
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .vormauerung, area: 0.5, height: 1.51)))
    }

    func testStairs() {
        XCTAssertNotNil(WoFlV.reasonNotDeducted(Deduction(kind: .treppe, area: 2, steps: 3)))
        XCTAssertNil(WoFlV.reasonNotDeducted(Deduction(kind: .treppe, area: 2, steps: 4)))
        var r = room(5, 4)
        r.deductions = [Deduction(kind: .treppe, area: 2.5, steps: 14)]
        XCTAssertEqual(WoFlV.evaluate(r).counted, 17.5)
    }

    func testNiches() {
        XCTAssertNil(WoFlV.reasonNicheNotCounted(Niche(kind: .fenster, width: 1.2, depth: 0.25, reachesFloor: true)))
        XCTAssertNotNil(WoFlV.reasonNicheNotCounted(Niche(kind: .fenster, width: 1.2, depth: 0.25, reachesFloor: false)))
        XCTAssertNotNil(WoFlV.reasonNicheNotCounted(Niche(kind: .wand, width: 1, depth: 0.13, reachesFloor: true)))
        XCTAssertNil(WoFlV.reasonNicheNotCounted(Niche(kind: .wand, width: 1, depth: 0.14, reachesFloor: true)))
        XCTAssertNotNil(WoFlV.reasonNicheNotCounted(Niche(kind: .tuer, width: 0.9, depth: 0.4, reachesFloor: true)))
        var r = room(4, 3)
        r.niches = [Niche(kind: .fenster, width: 1.2, depth: 0.25, reachesFloor: true),
                    Niche(kind: .tuer, width: 0.9, depth: 0.3, reachesFloor: true)]
        let res = WoFlV.evaluate(r)
        XCTAssertEqual(res.counted, 12.3)
        XCTAssertEqual(res.lines.filter { !$0.applied }.count, 1)
    }

    func testOutdoorAndClosedRooms() {
        XCTAssertEqual(WoFlV.evaluate(room(4, 2, kind: .balkon)).counted, 2)
        var hq = room(4, 2, kind: .terrasse)
        hq.highQualityOutdoor = true
        XCTAssertEqual(WoFlV.evaluate(hq).counted, 4)
        XCTAssertEqual(WoFlV.evaluate(room(4, 2, kind: .wintergartenUnbeheizt)).counted, 4)
        XCTAssertEqual(WoFlV.evaluate(room(4, 2, kind: .wintergartenBeheizt)).counted, 8)
        XCTAssertEqual(WoFlV.evaluate(room(4, 2, kind: .schwimmbadUnbeheizt)).counted, 4)
        for kind in [RoomKind.keller, .waschkueche, .heizungsraum, .garage, .dachboden] {
            XCTAssertEqual(WoFlV.evaluate(room(4, 2, kind: kind)).counted, 0, "\(kind)")
        }
    }

    func testHighQualityOnlyMattersOutside() {
        var r = room(4, 2)
        r.highQualityOutdoor = true
        XCTAssertEqual(WoFlV.evaluate(r).counted, 8)
    }

    func testRoundingToTwoDecimals() {
        // 3.60 × 1.40 × 25 % = 1.26; 1.5 × 0.75 × 25 % = 0.28125 → 0.28.
        XCTAssertEqual(WoFlV.evaluate(room(3.6, 1.4, kind: .balkon)).counted, 1.26)
        XCTAssertEqual(WoFlV.evaluate(room(1.5, 0.75, kind: .balkon)).counted, 0.28)
        // 1.125 rounds up like on paper.
        XCTAssertEqual(Format.round(1.125), 1.13)
        XCTAssertEqual(Format.round(-1.125), -1.13)
    }

    func testToleranceDependsOnSource() {
        XCTAssertEqual(WoFlV.evaluate(room(10, 5, source: .scan)).tolerance, 1, accuracy: 1e-9)
        XCTAssertEqual(WoFlV.evaluate(room(10, 5, source: .manual)).tolerance, 0.5, accuracy: 1e-9)
    }

    func testRoomKindGuess() {
        XCTAssertEqual(RoomKind.guess(from: "Wohnküche"), .kueche)
        XCTAssertEqual(RoomKind.guess(from: "Gäste-WC"), .bad)
        XCTAssertEqual(RoomKind.guess(from: "Balkon Süd"), .balkon)
        XCTAssertEqual(RoomKind.guess(from: "Kinderzimmer"), .wohnraum)
        XCTAssertEqual(RoomKind.guess(from: "Kellerraum"), .keller)
    }

    func testEveryKindHasAGroupAndLabel() {
        for g in RoomKind.Group.allCases { XCTAssertFalse(g.kinds.isEmpty) }
        XCTAssertEqual(RoomKind.Group.allCases.flatMap(\.kinds).count, RoomKind.allCases.count)
        XCTAssertTrue(RoomKind.allCases.allSatisfy { !$0.label.isEmpty })
    }
}
