import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the pages of a notebook lie when it is one long sheet to scroll: below each other, each in the middle.
/// All in page points, before zooming.
public struct PageStack: Equatable, Sendable {
    public static let gap = 14.0

    public let frames: [CGRect]
    public let size: CGSize

    public init(_ pages: [NotebookPage]) {
        let width = pages.map(\.width).max() ?? NotebookPage.a4.width
        var y = 0.0
        var frames: [CGRect] = []
        frames.reserveCapacity(pages.count)
        for p in pages {
            frames.append(CGRect(x: (width - p.width) / 2, y: y, width: p.width, height: p.height))
            y += p.height + PageStack.gap
        }
        self.frames = frames
        size = CGSize(width: width, height: max(y - PageStack.gap, 1))
    }

    /// The page at this height; in a gap the nearer one, above and below the ends the first and the last.
    public func index(at y: Double) -> Int {
        guard !frames.isEmpty else { return 0 }
        var low = 0, high = frames.count - 1
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxY + PageStack.gap / 2 < y { low = mid + 1 } else { high = mid }
        }
        return low
    }

    public func indices(in area: CGRect) -> Range<Int> {
        guard !frames.isEmpty, area.height > 0 else { return 0..<0 }
        return index(at: area.minY)..<(index(at: area.maxY) + 1)
    }

    /// The page that fills most of what is visible, the upper one of two alike.
    public func mostVisible(in area: CGRect) -> Int {
        let range = indices(in: area)
        func shown(_ i: Int) -> Double { min(frames[i].maxY, area.maxY) - max(frames[i].minY, area.minY) }
        return range.reduce(range.lowerBound) { shown($1) > shown($0) + 0.5 ? $1 : $0 }
    }

    /// Whose stroke this is: the page its middle lies on, or the nearest. Never nil, so nothing a student moved
    /// into the gap gets lost.
    public func owner(of stroke: CGRect) -> Int { index(at: stroke.midY) }

    /// Whether any of it is on paper.
    public func touchesPaper(_ stroke: CGRect) -> Bool {
        indices(in: stroke.height > 0 ? stroke : stroke.insetBy(dx: 0, dy: -0.5)).contains { frames[$0].intersects(stroke.insetBy(dx: -0.01, dy: -0.01)) }
    }

    /// The pages whose ink is live at the same time: outwards from the open one until `budget` strokes are together.
    /// The pages next to it always belong to it. Pages without ink cost nothing, so a normal notebook is live as a whole.
    public static func window(around i: Int, weights: [Int], budget: Int) -> Range<Int> {
        guard weights.indices.contains(i) else { return 0..<0 }
        var low = max(i - 1, 0), high = min(i + 2, weights.count)
        var sum = weights[low..<high].reduce(0, +)
        var up = true, down = true
        while up || down {
            if up { up = low > 0 && sum + weights[low - 1] <= budget; if up { low -= 1; sum += weights[low] } }
            if down { down = high < weights.count && sum + weights[high] <= budget; if down { sum += weights[high]; high += 1 } }
        }
        return low..<high
    }
}
