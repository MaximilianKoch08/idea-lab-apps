import Foundation

/// A point on the floor, in metres.
public struct Point: Codable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: Point) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }
}

/// One rectangle of a hand-measured room (length × width in metres). An L-shaped room is two rectangles.
public struct RectPiece: Codable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var length: Double
    public var width: Double

    public init(id: UUID = UUID(), length: Double, width: Double) {
        self.id = id
        self.length = length
        self.width = width
    }

    public var area: Double { max(0, length) * max(0, width) }
}

/// The floor of a room: either a polygon (from a scan, finished wall surfaces) or rectangles measured by hand.
public enum FloorShape: Codable, Equatable {
    case polygon([Point])
    case rectangles([RectPiece])

    public var area: Double {
        switch self {
        case .polygon(let pts): return PolygonMath.area(pts)
        case .rectangles(let pieces): return pieces.reduce(0) { $0 + $1.area }
        }
    }

    public var isEmpty: Bool { area <= 0 }

    /// Closed outlines in metres for drawing a sketch. Rectangles are stacked top to bottom, left-aligned,
    /// so a corridor measured as two pieces reads as an L.
    public var outlines: [[Point]] {
        switch self {
        case .polygon(let pts):
            return pts.count >= 3 ? [PolygonMath.aligned(pts)] : []
        case .rectangles(let pieces):
            var y = 0.0
            var result: [[Point]] = []
            for p in pieces where p.area > 0 {
                result.append([Point(0, y), Point(p.length, y), Point(p.length, y + p.width), Point(0, y + p.width)])
                y += p.width
            }
            return result
        }
    }

    /// Bounding box of `outlines`: (width, height) in metres.
    public var boundingSize: (width: Double, height: Double) {
        let all = outlines.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return (0, 0) }
        return (maxX - minX, maxY - minY)
    }
}

/// Plane geometry for floor polygons.
public enum PolygonMath {
    /// Shoelace formula. Positive for counter-clockwise order.
    public static func signedArea(_ pts: [Point]) -> Double {
        guard pts.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<pts.count {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    public static func area(_ pts: [Point]) -> Double { abs(signedArea(pts)) }

    public static func perimeter(_ pts: [Point]) -> Double {
        guard pts.count >= 2 else { return 0 }
        return (0..<pts.count).reduce(0) { $0 + pts[$1].distance(to: pts[($1 + 1) % pts.count]) }
    }

    /// Even-odd point-in-polygon test (points exactly on an edge may go either way).
    public static func contains(_ pts: [Point], _ p: Point) -> Bool {
        guard pts.count >= 3 else { return false }
        var inside = false
        var j = pts.count - 1
        for i in 0..<pts.count {
            let a = pts[i], b = pts[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Edges as (start, end) pairs, closing the ring.
    public static func edges(_ pts: [Point]) -> [(Point, Point)] {
        guard pts.count >= 2 else { return [] }
        return (0..<pts.count).map { (pts[$0], pts[($0 + 1) % pts.count]) }
    }

    /// Drops points closer than `minDistance` to their neighbour and points lying (within `tolerance` metres)
    /// on the straight line between their neighbours.
    public static func cleaned(_ input: [Point], minDistance: Double = 0.02, tolerance: Double = 0.01) -> [Point] {
        var pts = input
        var changed = true
        while changed && pts.count > 3 {
            changed = false
            for i in 0..<pts.count {
                let prev = pts[(i - 1 + pts.count) % pts.count], cur = pts[i], next = pts[(i + 1) % pts.count]
                if cur.distance(to: next) < minDistance || distanceFromLine(cur, prev, next) < tolerance {
                    pts.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return pts
    }

    /// Distance of `p` from the line through `a` and `b`.
    static func distanceFromLine(_ p: Point, _ a: Point, _ b: Point) -> Double {
        let len = a.distance(to: b)
        guard len > 1e-9 else { return p.distance(to: a) }
        let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
        return abs(cross) / len
    }

    /// Builds a closed floor outline from wall segments seen from above (any order, any direction).
    /// Segments are chained by their nearest endpoints; ends closer than `snap` metres become one corner.
    public static func fromSegments(_ segments: [(Point, Point)], snap: Double = 0.3) -> [Point] {
        let segs = segments.filter { $0.0.distance(to: $0.1) > 0.05 }
        guard let first = segs.first else { return [] }
        var remaining = Array(segs.dropFirst())
        var pts = [first.0, first.1]
        while !remaining.isEmpty {
            let end = pts[pts.count - 1]
            var best = 0, bestDistance = Double.infinity, flip = false
            for (i, s) in remaining.enumerated() {
                let d0 = end.distance(to: s.0), d1 = end.distance(to: s.1)
                if d0 < bestDistance { best = i; bestDistance = d0; flip = false }
                if d1 < bestDistance { best = i; bestDistance = d1; flip = true }
            }
            let s = remaining.remove(at: best)
            let (a, b) = flip ? (s.1, s.0) : (s.0, s.1)
            if bestDistance <= snap {
                pts[pts.count - 1] = mid(end, a)
            } else {
                pts.append(a)
            }
            pts.append(b)
        }
        if pts.count > 3, pts[0].distance(to: pts[pts.count - 1]) <= snap {
            pts[0] = mid(pts[0], pts[pts.count - 1])
            pts.removeLast()
        }
        return cleaned(pts)
    }

    static func mid(_ a: Point, _ b: Point) -> Point { Point((a.x + b.x) / 2, (a.y + b.y) / 2) }

    /// Flattens 3D corners (x, y, z) onto the plane they lie in by keeping the two axes with the largest
    /// projected area. A floor scanned in a y-up world keeps x and z; a polygon given in its own plane keeps x and y.
    public static func planar(_ points: [(Double, Double, Double)]) -> [Point] {
        let xy = points.map { Point($0.0, $0.1) }
        let xz = points.map { Point($0.0, $0.2) }
        let yz = points.map { Point($0.1, $0.2) }
        return [xy, xz, yz].max { area($0) < area($1) } ?? xy
    }

    /// Rotates the polygon so its longest edge is horizontal, makes it counter-clockwise and moves it to (0, 0).
    /// Area and edge lengths stay the same; only the drawing gets tidy.
    public static func aligned(_ input: [Point]) -> [Point] {
        guard input.count >= 3 else { return input }
        var pts: [Point] = signedArea(input) < 0 ? Array(input.reversed()) : input
        let longest = edges(pts).max { $0.0.distance(to: $0.1) < $1.0.distance(to: $1.1) }!
        let angle = atan2(longest.1.y - longest.0.y, longest.1.x - longest.0.x)
        let c = cos(-angle), s = sin(-angle)
        pts = pts.map { Point($0.x * c - $0.y * s, $0.x * s + $0.y * c) }
        let minX = pts.map(\.x).min()!, minY = pts.map(\.y).min()!
        return pts.map { Point(snapZero($0.x - minX), snapZero($0.y - minY)) }
    }

    private static func snapZero(_ v: Double) -> Double { abs(v) < 1e-9 ? 0 : v }

    /// The polygon as one rectangle, but only when it really is one: after aligning its longest wall, it has
    /// four corners, each within `tolerance` metres (about 2 cm) of a corner of its bounding box.
    /// Nil for L-shapes, slanted walls and anything else, so a room is never silently enlarged.
    public static func rectangle(from input: [Point], tolerance: Double = 0.02) -> RectPiece? {
        guard input.count >= 4 else { return nil }
        let pts = cleaned(aligned(input), minDistance: tolerance, tolerance: tolerance)
        guard pts.count == 4,
              let maxX = pts.map(\.x).max(), let maxY = pts.map(\.y).max(),
              let minX = pts.map(\.x).min(), let minY = pts.map(\.y).min() else { return nil }
        var corners = Set<Int>()
        for p in pts {
            let atMinX = abs(p.x - minX) <= tolerance, atMaxX = abs(p.x - maxX) <= tolerance
            let atMinY = abs(p.y - minY) <= tolerance, atMaxY = abs(p.y - maxY) <= tolerance
            guard atMinX != atMaxX, atMinY != atMaxY else { return nil }
            corners.insert((atMaxX ? 1 : 0) + (atMaxY ? 2 : 0))
        }
        guard corners.count == 4 else { return nil }
        let w = maxX - minX, h = maxY - minY
        guard w > tolerance, h > tolerance else { return nil }
        return RectPiece(length: Format.round(w), width: Format.round(h))
    }

    /// The bounding box of the aligned polygon as one rectangle (rounded to centimetres). Bigger than the room
    /// unless the room is a rectangle; the app asks before using it.
    public static func boundingRectangle(_ input: [Point]) -> RectPiece {
        let pts = input.count >= 3 ? aligned(input) : input
        let w = (pts.map(\.x).max() ?? 0) - (pts.map(\.x).min() ?? 0)
        let h = (pts.map(\.y).max() ?? 0) - (pts.map(\.y).min() ?? 0)
        return RectPiece(length: Format.round(w), width: Format.round(h))
    }
}

/// One measured wall (or side of a hand-measured rectangle) for the report's "Aufmaß".
public struct WallMeasure: Equatable {
    /// "a", "b", "c" … as written on the sketch.
    public let letter: String
    /// "Wand a", or "a: Länge" for a rectangle.
    public let label: String
    public let length: Double

    public init(letter: String, label: String, length: Double) {
        self.letter = letter
        self.label = label
        self.length = length
    }
}

public extension FloorShape {
    /// "a" … "z", then "w27", "w28" … for very detailed scans.
    static func wallLetter(_ index: Int) -> String {
        guard index >= 0 else { return "" }
        if index < 26, let scalar = UnicodeScalar(97 + index) { return String(Character(scalar)) }
        return "w\(index + 1)"
    }

    /// Every wall of a polygon (in the order of `outlines`), or length and width of every rectangle.
    var walls: [WallMeasure] {
        switch self {
        case .polygon:
            guard let ring = outlines.first else { return [] }
            return PolygonMath.edges(ring).enumerated().map { i, e in
                let letter = Self.wallLetter(i)
                return WallMeasure(letter: letter, label: "Wand \(letter)", length: e.0.distance(to: e.1))
            }
        case .rectangles(let pieces):
            let used = pieces.filter { $0.area > 0 }
            var result: [WallMeasure] = []
            for (i, p) in used.enumerated() {
                let suffix = used.count > 1 ? " \(i + 1)" : ""
                let l = Self.wallLetter(2 * i), w = Self.wallLetter(2 * i + 1)
                result.append(WallMeasure(letter: l, label: "\(l): Länge\(suffix)", length: p.length))
                result.append(WallMeasure(letter: w, label: "\(w): Breite\(suffix)", length: p.width))
            }
            return result
        }
    }

    /// The letter of edge `edge` of `outlines[ring]`, matching `walls`.
    func wallLetter(ring: Int, edge: Int) -> String {
        switch self {
        case .polygon: return ring == 0 ? Self.wallLetter(edge) : ""
        case .rectangles: return Self.wallLetter(2 * ring + edge % 2)
        }
    }
}
