import Foundation

/// The pens on the table: which one is in the hand, and the colours and widths of each. The app turns it into PencilKit's
/// tools and keeps it between starts.
public struct PenCase: Codable, Equatable, Sendable {
    public enum Tool: String, Codable, CaseIterable, Sendable {
        case pen, marker, eraser, lasso

        public var label: String {
            switch self {
            case .pen: return "Stift"
            case .marker: return "Textmarker"
            case .eraser: return "Radierer"
            case .lasso: return "Lasso"
            }
        }
    }

    public enum Nib: String, Codable, CaseIterable, Sendable {
        case ball, fountain, pencil

        public var label: String {
            switch self {
            case .ball: return "Kuli"
            case .fountain: return "Füller"
            case .pencil: return "Bleistift"
            }
        }

        /// The same width looks alike with each: a fountain pen is broader than a ballpoint, a pencil broader still.
        public var breadth: Double {
            switch self {
            case .ball: return 1
            case .fountain: return 1.7
            case .pencil: return 2.6
            }
        }
    }

    /// The colours and widths of one pen, and which of them are picked.
    public struct Inks: Codable, Equatable, Sendable {
        /// 0xRRGGBB
        public var colors: [UInt32]
        public var color: Int
        public var widths: [Double]
        public var width: Int

        public init(colors: [UInt32], color: Int = 0, widths: [Double], width: Int = 1) {
            self.colors = colors
            self.color = color
            self.widths = widths
            self.width = width
        }

        public var currentColor: UInt32 { colors.indices.contains(color) ? colors[color] : colors.first ?? 0 }
        public var currentWidth: Double { widths.indices.contains(width) ? widths[width] : widths.first ?? 2 }
    }

    public var tool: Tool = .pen
    /// In the hand before this one: double tap on the Pencil.
    public var previous: Tool = .eraser
    public var nib: Nib = .ball
    public var pen = Inks(colors: [0x1C1C22, 0x1D4FB8, 0xC62F2B, 0x23804A, 0xE07B12], widths: [0.9, 1.5, 2.8])
    public var marker = Inks(colors: [0xFFD83D, 0x8BE07A, 0xFF9AC1, 0x7CC8FF], widths: [9, 15, 24])
    /// Takes away what it touches, or the whole stroke.
    public var erasesStrokes = true
    public var eraserWidths: [Double] = [8, 18, 36]
    public var eraserWidth = 1

    public init() {}

    /// To write or mark with: nil for the eraser and the lasso.
    public var inks: Inks? {
        get {
            switch tool {
            case .pen: return pen
            case .marker: return marker
            case .eraser, .lasso: return nil
            }
        }
        set {
            guard let newValue else { return }
            if tool == .pen { pen = newValue } else if tool == .marker { marker = newValue }
        }
    }

    public mutating func pick(_ t: Tool) {
        guard t != tool else { return }
        (previous, tool) = (tool, t)
    }

    /// Double tap on the Pencil: to the eraser and back.
    public mutating func switchEraser() { pick(tool == .eraser ? (previous == .eraser ? .pen : previous) : .eraser) }
    public mutating func switchPrevious() { pick(previous) }

    /// A new colour in the place of the picked one.
    public mutating func setColor(_ c: UInt32) {
        guard var i = inks, i.colors.indices.contains(i.color) else { return }
        i.colors[i.color] = c & 0xFFFFFF
        inks = i
    }

    public mutating func setWidth(_ w: Double) {
        guard var i = inks, i.widths.indices.contains(i.width) else { return }
        i.widths[i.width] = w
        inks = i
    }

    /// What was kept by another version may be broken: then everything starts anew.
    public static func read(_ raw: Data?) -> PenCase {
        guard let raw, let p = try? JSONDecoder().decode(PenCase.self, from: raw),
              [p.pen, p.marker].allSatisfy({ $0.colors.indices.contains($0.color) && $0.widths.indices.contains($0.width) }), p.eraserWidths.indices.contains(p.eraserWidth)
        else { return PenCase() }
        return p
    }
}
