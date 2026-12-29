import PencilKit
import UIKit
import FaecherCore

/// Pictures of strokes. PencilKit makes them by waiting for the graphics chip, and to load its paper texture it needs a
/// free thread of the system meanwhile. Several at once on Swift's few shared threads left none: everything stood still
/// for good, the canvas included. So they are made one after the other, on threads of their own.
enum InkPictures {
    private static let small = DispatchQueue(label: "de.maxkoch.faecher.schriftbilder", qos: .userInitiated)
    /// A whole notebook as a PDF takes seconds; the page pictures don't wait for it.
    private static let export = DispatchQueue(label: "de.maxkoch.faecher.pdfausgabe", qos: .userInitiated)

    static func make<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in small.async { c.resume(returning: autoreleasepool(invoking: work)) } }
    }

    static func export<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in export.async { c.resume(with: Result(catching: work)) } }
    }
}

/// One long notebook, one canvas: the pages' strokes are put together into one drawing and taken apart again.
/// The files stay one per page (`InkStore`).
enum InkStack {
    static func compose(_ parts: [(frame: CGRect, drawing: PKDrawing)]) -> PKDrawing {
        var strokes: [PKStroke] = []
        for p in parts where !p.drawing.strokes.isEmpty {
            strokes += p.drawing.transformed(using: CGAffineTransform(translationX: p.frame.minX, y: p.frame.minY)).strokes
        }
        return PKDrawing(strokes: strokes)
    }

    /// Strokes of the long sheet as a page's own drawing.
    static func onPage(_ strokes: [PKStroke], _ frame: CGRect) -> PKDrawing {
        PKDrawing(strokes: strokes).transformed(using: CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
    }

    /// What tells two strokes apart without looking at every point. Erasing a part changes the mask or the bounds.
    private struct Key: Hashable {
        let date: Date
        let bounds: CGRect
        let points: Int
        let color: UIColor
        let type: PKInk.InkType
        let move: CGPoint
        let mask: Int

        init(_ s: PKStroke) {
            date = s.path.creationDate
            points = s.path.count
            color = s.ink.color
            type = s.ink.inkType
            let b = s.renderBounds
            bounds = CGRect(x: b.minX.rounded(), y: b.minY.rounded(), width: b.width.rounded(), height: b.height.rounded())
            move = CGPoint(x: (s.transform.tx * 4).rounded(), y: (s.transform.ty * 4).rounded())
            var hash = Hasher()
            if let mask = s.mask {
                mask.cgPath.applyWithBlock { e in
                    hash.combine(e.pointee.type.rawValue)
                    if e.pointee.type != .closeSubpath {
                        hash.combine(Int(e.pointee.points[0].x * 4))
                        hash.combine(Int(e.pointee.points[0].y * 4))
                    }
                }
            }
            self.mask = s.mask == nil ? 0 : hash.finalize()
        }
    }

    private static func split(_ d: PKDrawing, _ stack: PageStack) -> [Int: (keys: [Key], strokes: [PKStroke])] {
        var out: [Int: (keys: [Key], strokes: [PKStroke])] = [:]
        for s in d.strokes {
            let b = s.renderBounds
            // Rubbed out completely, but still in the drawing.
            if b.isNull || b.isEmpty && s.path.count == 0 { continue }
            out[stack.owner(of: b), default: ([], [])].keys.append(Key(s))
            out[stack.owner(of: b)]!.strokes.append(s)
        }
        return out
    }

    /// The pages whose strokes differ between two states of the long sheet, with their new drawings. Takes a while
    /// with thousands of strokes; made to run away from the main thread.
    static func changes(from old: PKDrawing, to new: PKDrawing, _ stack: PageStack) -> [(index: Int, drawing: PKDrawing)] {
        let before = split(old, stack), after = split(new, stack)
        return Set(before.keys).union(after.keys).sorted().compactMap { i in
            guard before[i]?.keys != after[i]?.keys else { return nil }
            return (i, onPage(after[i]?.strokes ?? [], stack.frames[i]))
        }
    }
}
