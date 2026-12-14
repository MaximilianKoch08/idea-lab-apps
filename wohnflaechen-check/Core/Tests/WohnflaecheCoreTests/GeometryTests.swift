import XCTest
@testable import WohnflaecheCore

final class GeometryTests: XCTestCase {
    let rect = [Point(0, 0), Point(4, 0), Point(4, 3), Point(0, 3)]

    func testShoelaceRectangleBothDirections() {
        XCTAssertEqual(PolygonMath.area(rect), 12, accuracy: 1e-9)
        XCTAssertEqual(PolygonMath.area(rect.reversed()), 12, accuracy: 1e-9)
        XCTAssertGreaterThan(PolygonMath.signedArea(rect), 0)
        XCTAssertLessThan(PolygonMath.signedArea(Array(rect.reversed())), 0)
    }

    func testShoelaceLShape() {
        let l = [Point(0, 0), Point(6, 0), Point(6, 3.4), Point(5.1, 3.4), Point(5.1, 4.5), Point(0, 4.5)]
        XCTAssertEqual(PolygonMath.area(l), 6 * 4.5 - 0.9 * 1.1, accuracy: 1e-9)
    }

    func testDegeneratePolygons() {
        XCTAssertEqual(PolygonMath.area([]), 0)
        XCTAssertEqual(PolygonMath.area([Point(0, 0), Point(1, 1)]), 0)
        XCTAssertEqual(PolygonMath.area([Point(0, 0), Point(1, 1), Point(2, 2)]), 0, accuracy: 1e-12)
    }

    func testContains() {
        let l = [Point(0, 0), Point(6, 0), Point(6, 3.4), Point(5.1, 3.4), Point(5.1, 4.5), Point(0, 4.5)]
        XCTAssertTrue(PolygonMath.contains(l, Point(1, 1)))
        XCTAssertTrue(PolygonMath.contains(l, Point(5, 4)))
        XCTAssertFalse(PolygonMath.contains(l, Point(5.5, 4)))
        XCTAssertFalse(PolygonMath.contains(l, Point(-1, 1)))
        XCTAssertFalse(PolygonMath.contains([], Point(0, 0)))
    }

    func testPerimeter() {
        XCTAssertEqual(PolygonMath.perimeter(rect), 14, accuracy: 1e-9)
    }

    func testRectanglesShape() {
        let s = FloorShape.rectangles([RectPiece(length: 4.8, width: 1.25), RectPiece(length: 1.4, width: 1.5)])
        XCTAssertEqual(s.area, 6.0 + 2.1, accuracy: 1e-9)
        XCTAssertEqual(s.outlines.count, 2)
        XCTAssertEqual(s.boundingSize.width, 4.8, accuracy: 1e-9)
        XCTAssertEqual(s.boundingSize.height, 2.75, accuracy: 1e-9)
    }

    func testNegativeRectangleCountsZero() {
        XCTAssertEqual(FloorShape.rectangles([RectPiece(length: -2, width: 3)]).area, 0)
        XCTAssertTrue(FloorShape.rectangles([]).isEmpty)
    }

    func testCleanedRemovesDuplicatesAndCollinearPoints() {
        let messy = [Point(0, 0), Point(2, 0.001), Point(4, 0), Point(4, 0.005), Point(4, 3), Point(0, 3)]
        let c = PolygonMath.cleaned(messy)
        XCTAssertEqual(c.count, 4)
        XCTAssertEqual(PolygonMath.area(c), 12, accuracy: 0.05)
    }

    func testFromSegmentsShuffledAndReversed() {
        // A 4 × 3 room whose walls come in any order and direction, with corners a few cm apart.
        let segs: [(Point, Point)] = [
            (Point(4.02, 3), Point(0, 3.01)),
            (Point(0, 0), Point(4, 0)),
            (Point(0, 2.98), Point(0.01, 0.02)),
            (Point(4, 0.03), Point(4, 3)),
        ]
        let poly = PolygonMath.fromSegments(segs)
        XCTAssertEqual(poly.count, 4)
        XCTAssertEqual(PolygonMath.area(poly), 12, accuracy: 0.15)
    }

    func testFromSegmentsLShape() {
        let segs: [(Point, Point)] = [
            (Point(6, 0), Point(6, 3.4)),
            (Point(0, 4.5), Point(0, 0)),
            (Point(5.1, 3.4), Point(6, 3.4)),
            (Point(0, 0), Point(6, 0)),
            (Point(5.1, 4.5), Point(0, 4.5)),
            (Point(5.1, 3.4), Point(5.1, 4.5)),
        ]
        let poly = PolygonMath.fromSegments(segs)
        XCTAssertEqual(poly.count, 6)
        XCTAssertEqual(PolygonMath.area(poly), 26.01, accuracy: 1e-6)
    }

    func testFromSegmentsEmpty() {
        XCTAssertTrue(PolygonMath.fromSegments([]).isEmpty)
    }

    func testPlanarPicksFloorPlane() {
        // Floor corners in a y-up world at height −1.2 m.
        let corners: [(Double, Double, Double)] = [(0, -1.2, 0), (4, -1.2, 0), (4, -1.2, 3), (0, -1.2, 3)]
        XCTAssertEqual(PolygonMath.area(PolygonMath.planar(corners)), 12, accuracy: 1e-9)
        // Corners given in the surface's own plane (z = 0).
        let local: [(Double, Double, Double)] = [(-2, -1.5, 0), (2, -1.5, 0), (2, 1.5, 0), (-2, 1.5, 0)]
        XCTAssertEqual(PolygonMath.area(PolygonMath.planar(local)), 12, accuracy: 1e-9)
    }

    func testAlignedRotatesLongestEdgeFlat() {
        let a = 0.6
        let rotated = rect.map { Point($0.x * cos(a) - $0.y * sin(a) + 10, $0.x * sin(a) + $0.y * cos(a) - 5) }
        let aligned = PolygonMath.aligned(Array(rotated.reversed()))
        XCTAssertEqual(PolygonMath.area(aligned), 12, accuracy: 1e-9)
        XCTAssertGreaterThan(PolygonMath.signedArea(aligned), 0)
        XCTAssertEqual(aligned.map(\.x).min()!, 0, accuracy: 1e-9)
        XCTAssertEqual(aligned.map(\.y).min()!, 0, accuracy: 1e-9)
        XCTAssertEqual(aligned.map(\.x).max()!, 4, accuracy: 1e-9)
        XCTAssertEqual(aligned.map(\.y).max()!, 3, accuracy: 1e-9)
    }

    // MARK: Rectangle from a scanned outline

    func testRectangleFromRectangularPolygon() throws {
        let r = try XCTUnwrap(PolygonMath.rectangle(from: rect))
        XCTAssertEqual(r.length, 4)
        XCTAssertEqual(r.width, 3)
    }

    func testRectangleToleratesScanNoiseAndRotation() throws {
        // Corners off by up to 1 cm, a point in the middle of a wall, rotated and shifted like a scan.
        let noisy = [Point(0, 0), Point(2.0, 0.004), Point(4.01, 0), Point(4.0, 3.01), Point(-0.005, 2.995)]
        let a = -1.1
        let rotated = noisy.map { Point($0.x * cos(a) - $0.y * sin(a) + 3, $0.x * sin(a) + $0.y * cos(a) + 7) }
        let r = try XCTUnwrap(PolygonMath.rectangle(from: rotated))
        XCTAssertEqual(r.length, 4.0, accuracy: 0.03)
        XCTAssertEqual(r.width, 3.0, accuracy: 0.03)
        XCTAssertEqual(r.area, PolygonMath.area(noisy), accuracy: 0.15)
    }

    func testLShapeIsNotARectangle() {
        let l = [Point(0, 0), Point(6, 0), Point(6, 3.4), Point(5.1, 3.4), Point(5.1, 4.5), Point(0, 4.5)]
        XCTAssertNil(PolygonMath.rectangle(from: l))
        // A 5 cm step is still an L, not noise.
        let step = [Point(0, 0), Point(4, 0), Point(4, 2.95), Point(3, 2.95), Point(3, 3), Point(0, 3)]
        XCTAssertNil(PolygonMath.rectangle(from: step))
        // Slanted wall and triangle.
        XCTAssertNil(PolygonMath.rectangle(from: [Point(0, 0), Point(4, 0), Point(4, 3), Point(0.5, 3)]))
        XCTAssertNil(PolygonMath.rectangle(from: [Point(0, 0), Point(4, 0), Point(0, 3)]))
    }

    func testBoundingRectangleOfLShape() {
        let l = [Point(0, 0), Point(6, 0), Point(6, 3.4), Point(5.1, 3.4), Point(5.1, 4.5), Point(0, 4.5)]
        let box = PolygonMath.boundingRectangle(l)
        XCTAssertEqual(box.length, 6)
        XCTAssertEqual(box.width, 4.5)
        XCTAssertEqual(box.area, 27, accuracy: 1e-9)
        XCTAssertEqual(PolygonMath.area(l), 26.01, accuracy: 1e-9)
    }

    func testWallLetters() {
        XCTAssertEqual(FloorShape.wallLetter(0), "a")
        XCTAssertEqual(FloorShape.wallLetter(25), "z")
        XCTAssertEqual(FloorShape.wallLetter(26), "w27")
        let rects = FloorShape.rectangles([RectPiece(length: 4, width: 2), RectPiece(length: 0, width: 0), RectPiece(length: 1, width: 1.5)])
        XCTAssertEqual(rects.walls.map(\.label), ["a: Länge 1", "b: Breite 1", "c: Länge 2", "d: Breite 2"])
        XCTAssertEqual(rects.wallLetter(ring: 1, edge: 0), "c")
        XCTAssertEqual(rects.wallLetter(ring: 1, edge: 3), "d")
        let poly = FloorShape.polygon(rect)
        XCTAssertEqual(poly.walls.map(\.letter), ["a", "b", "c", "d"])
        XCTAssertEqual(poly.walls.map(\.length).reduce(0, +), 14, accuracy: 1e-9)
        XCTAssertEqual(poly.wallLetter(ring: 0, edge: 2), "c")
    }
}
