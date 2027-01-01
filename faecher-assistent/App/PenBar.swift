import PencilKit
import SwiftUI
import UIKit
import FaecherCore

/// The pens, one case for the whole app: two notebooks side by side write with the same one, and colour and width are
/// there again the next time.
@MainActor
@Observable
final class Pens {
    static let shared = Pens()
    private static let key = "stift.kasten"
    /// Screenshots and touch tests always begin with the same pens.
    @ObservationIgnored private let isKept = !ProcessInfo.processInfo.arguments.contains("-screenshotScene")

    var kit: PenCase {
        didSet { if isKept, kit != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(kit), forKey: Self.key) } }
    }
    var hasRuler = false

    private init() { kit = isKept ? PenCase.read(UserDefaults.standard.data(forKey: Self.key)) : PenCase() }
}

extension PenCase.Nib {
    var ink: PKInkingTool.InkType {
        switch self {
        case .ball: return .monoline
        case .fountain: return .fountainPen
        case .pencil: return .pencil
        }
    }
}

extension PenCase {
    /// What the canvas writes with.
    var pencilKitTool: PKTool {
        func inking(_ type: PKInkingTool.InkType, _ i: Inks, breadth: Double = 1) -> PKTool {
            let r = type.validWidthRange
            return PKInkingTool(type, color: UIColor(rgb: i.currentColor), width: min(max(i.currentWidth * breadth, r.lowerBound), r.upperBound))
        }
        switch tool {
        case .pen: return inking(nib.ink, pen, breadth: nib.breadth)
        case .marker: return inking(.marker, marker)
        case .eraser: return erasesStrokes ? PKEraserTool(.vector) : PKEraserTool(.fixedWidthBitmap, width: eraserWidths[eraserWidth])
        case .lasso: return PKLassoTool()
        }
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }

    var rgb: UInt32 {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func part(_ c: CGFloat) -> UInt32 { UInt32((min(max(c, 0), 1) * 255).rounded()) }
        return part(r) << 16 | part(g) << 8 | part(b)
    }
}

/// The bar above an open notebook: every pen, its colours and its widths one tap away. It has its own row, so it never
/// lies on the paper.
struct PenBar: View {
    @Binding var isTyping: Bool
    /// Colours and widths of the pen in the hand, in full.
    @Binding var showsOptions: Bool
    /// Two things side by side, or an iPhone: colours get a second row.
    let isNarrow: Bool
    @Binding var fingerWrites: Bool
    let canUndo: Bool
    let canRedo: Bool
    let undo: () -> Void
    let redo: () -> Void
    @Bindable private var pens = Pens.shared

    init(isTyping: Binding<Bool>, showsOptions: Binding<Bool>, isNarrow: Bool, fingerWrites: Binding<Bool>, canUndo: Bool, canRedo: Bool, undo: @escaping () -> Void, redo: @escaping () -> Void) {
        _isTyping = isTyping
        _showsOptions = showsOptions
        _fingerWrites = fingerWrites
        self.isNarrow = isNarrow
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.undo = undo
        self.redo = redo
    }

    var body: some View {
        Group {
            if isNarrow {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { tools; Spacer(minLength: 4); history }
                    HStack(spacing: 0) { details; Spacer(minLength: 0); if pens.hasRuler, !isTyping { ruler } }.frame(height: 44)
                }
            } else {
                HStack(spacing: 10) {
                    tools
                    separator
                    details
                    if !isTyping {
                        separator
                        ruler
                    }
                    Spacer(minLength: 0)
                    history
                }
            }
        }
        .padding(.horizontal, isNarrow ? 6 : 14)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.rule).frame(height: 0.5) }
        // Symbols and swatches in one row: bigger ones would push each other out of it.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stifte")
    }

    private var separator: some View { Rectangle().fill(Palette.rule).frame(width: 1, height: 26) }

    // MARK: Tools

    private var tools: some View {
        HStack(spacing: 2) {
            ForEach(PenCase.Tool.allCases, id: \.self) { t in
                let isPicked = !isTyping && pens.kit.tool == t
                Button { pick(t) } label: {
                    BarSymbol(name: symbol(t), isPicked: isPicked, ink: ink(of: t))
                }
                .accessibilityLabel(t.label)
                .accessibilityAddTraits(isPicked ? .isSelected : [])
                .accessibilityHint(isPicked && t != .lasso ? "Öffnet Farben und Stärke" : "")
                .popover(isPresented: options(of: t), arrowEdge: UIDevice.current.userInterfaceIdiom == .pad ? .top : .bottom) {
                    PenOptions(fingerWrites: $fingerWrites).presentationCompactAdaptation(.popover)
                }
            }
            Button { isTyping = true } label: { BarSymbol(name: "character.textbox", isPicked: isTyping) }
                .accessibilityLabel("Text und Bilder")
                .accessibilityAddTraits(isTyping ? .isSelected : [])
                .keyboardShortcut("t", modifiers: .command)
        }
        .buttonStyle(.plain)
    }

    private func pick(_ t: PenCase.Tool) {
        if isTyping { isTyping = false; pens.kit.pick(t); return }
        // The one in the hand once more: its colours and widths.
        if pens.kit.tool == t, t != .lasso { showsOptions = true } else { pens.kit.pick(t) }
    }

    private func options(of t: PenCase.Tool) -> Binding<Bool> {
        Binding(get: { showsOptions && !isTyping && pens.kit.tool == t && t != .lasso }, set: { if !$0 { showsOptions = false } })
    }

    private func symbol(_ t: PenCase.Tool) -> String {
        switch t {
        case .pen: return pens.kit.nib.symbol
        case .marker: return "highlighter"
        case .eraser: return "eraser"
        case .lasso: return "lasso"
        }
    }

    private func ink(of t: PenCase.Tool) -> UInt32? {
        switch t {
        case .pen: return pens.kit.pen.currentColor
        case .marker: return pens.kit.marker.currentColor
        case .eraser, .lasso: return nil
        }
    }

    /// It stays when another tool is picked, so it can be put away with each.
    private var ruler: some View {
        Button { pens.hasRuler.toggle() } label: { BarSymbol(name: "ruler", isPicked: pens.hasRuler) }
            .buttonStyle(.plain)
            .accessibilityLabel("Lineal")
            .accessibilityAddTraits(pens.hasRuler ? .isSelected : [])
    }

    private var history: some View {
        HStack(spacing: 0) {
            Button(action: undo) { BarSymbol(name: "arrow.uturn.backward").opacity(canUndo ? 1 : 0.3) }.accessibilityLabel("Rückgängig").disabled(!canUndo)
            Button(action: redo) { BarSymbol(name: "arrow.uturn.forward").opacity(canRedo ? 1 : 0.3) }.accessibilityLabel("Wiederholen").disabled(!canRedo)
        }
        .buttonStyle(.plain)
    }

    // MARK: Colours and widths

    @ViewBuilder
    private var details: some View {
        if isTyping {
            hint("Tipp auf die Seite, um zu schreiben, oder auf ein Bild, um es zu verschieben.")
        } else if let inks = pens.kit.inks {
            HStack(spacing: isNarrow ? 0 : 2) {
                ForEach(inks.colors.indices, id: \.self) { i in
                    Button {
                        if inks.color == i { showsOptions = true } else { pens.kit.inks?.color = i }
                    } label: { Swatch(rgb: inks.colors[i], isPicked: inks.color == i, width: isNarrow ? 38 : 44) }
                        .accessibilityHint(inks.color == i ? "Öffnet andere Farben" : "")
                }
                separator.padding(.horizontal, isNarrow ? 3 : 8)
                ForEach(inks.widths.indices, id: \.self) { i in
                    Button {
                        if inks.width == i { showsOptions = true } else { pens.kit.inks?.width = i }
                    } label: { WidthMark(width: inks.widths[i], isMarker: pens.kit.tool == .marker, isPicked: inks.width == i) }
                        .accessibilityLabel(["Dünn", "Mittel", "Dick"][min(i, 2)])
                        .accessibilityAddTraits(inks.width == i ? .isSelected : [])
                }
            }
            .buttonStyle(.plain)
        } else if pens.kit.tool == .eraser {
            HStack(spacing: 8) {
                EraserPicker().frame(width: 220)
                if !pens.kit.erasesStrokes {
                    HStack(spacing: 0) {
                        ForEach(pens.kit.eraserWidths.indices, id: \.self) { i in
                            Button { pens.kit.eraserWidth = i } label: {
                                Circle().strokeBorder(pens.kit.eraserWidth == i ? Palette.accent : Palette.muted, lineWidth: pens.kit.eraserWidth == i ? 2.5 : 1.5)
                                    .frame(width: 9 + CGFloat(i) * 6, height: 9 + CGFloat(i) * 6)
                                    .frame(width: 36, height: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel(["Klein", "Mittel", "Groß"][min(i, 2)])
                            .accessibilityAddTraits(pens.kit.eraserWidth == i ? .isSelected : [])
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, isNarrow ? 6 : 0)
        } else {
            hint("Umkreise etwas Geschriebenes, dann zieh es oder tipp es an.")
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Palette.muted).lineLimit(2).padding(.leading, isNarrow ? 8 : 0)
    }
}

extension PenCase.Nib {
    var symbol: String {
        switch self {
        case .ball: return "pencil.tip"
        case .fountain: return "pencil.and.outline"
        case .pencil: return "pencil"
        }
    }
}

/// A symbol of the bar; the pens carry the colour they write with.
private struct BarSymbol: View {
    let name: String
    var isPicked = false
    var ink: UInt32?

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: name).font(.system(size: 18, weight: isPicked ? .semibold : .regular)).frame(height: 22)
            if let ink { Capsule().fill(Color(uiColor: UIColor(rgb: ink))).overlay(Capsule().stroke(Palette.ink.opacity(0.25), lineWidth: 0.5)).frame(width: 20, height: 4) }
        }
        .foregroundStyle(isPicked ? Palette.accent : Palette.ink)
        .frame(width: 42, height: 42)
        .background(isPicked ? Palette.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .frame(height: 44)
        .contentShape(Rectangle())
    }
}

private struct Swatch: View {
    let rgb: UInt32
    let isPicked: Bool
    var width: CGFloat = 44

    var body: some View {
        Circle().fill(Color(uiColor: UIColor(rgb: rgb)))
            .overlay(Circle().strokeBorder(Palette.ink.opacity(0.2), lineWidth: 0.5))
            .frame(width: 24, height: 24)
            .padding(3.5)
            .overlay { if isPicked { Circle().strokeBorder(Palette.accent, lineWidth: 2.5) } }
            .frame(width: width, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(UIColor(rgb: rgb).accessibilityName)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// A short line as thick as the pen writes.
private struct WidthMark: View {
    let width: Double
    let isMarker: Bool
    let isPicked: Bool

    var body: some View {
        Capsule().fill(isPicked ? Palette.accent : Palette.ink.opacity(0.75))
            .frame(width: 20, height: min(max(isMarker ? width * 0.55 : width * 2, 1.5), 16))
            .frame(width: 36, height: 36)
            .background(isPicked ? Palette.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .frame(width: 38, height: 44)
            .contentShape(Rectangle())
    }
}

private struct EraserPicker: View {
    @Bindable private var pens = Pens.shared

    var body: some View {
        Picker("Radierer", selection: $pens.kit.erasesStrokes) {
            Text("Ganze Striche").tag(true)
            Text("Genau").tag(false)
        }
        .pickerStyle(.segmented)
    }
}

/// The pen in the hand, in full: kind, width, any colour, ruler, writing with the finger.
private struct PenOptions: View {
    @Binding var fingerWrites: Bool
    @Bindable private var pens = Pens.shared

    init(fingerWrites: Binding<Bool>) { _fingerWrites = fingerWrites }

    private static let colors: [UInt32] = [0x1C1C22, 0x6B6F76, 0x1D4FB8, 0x1889C7, 0x12857F, 0x23804A,
                                           0x8A9A2B, 0xE0A800, 0xE07B12, 0xC62F2B, 0xC93A78, 0x7A3FB0]
    private static let markers: [UInt32] = [0xFFD83D, 0xFFB84D, 0xFF9A8B, 0xFF9AC1, 0xD3A6FF, 0xA5B4FF,
                                            0x7CC8FF, 0x7BE0D6, 0x8BE07A, 0xCBE86B, 0xD9D2C3, 0xC4C8CE]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if pens.kit.tool == .pen {
                Picker("Art", selection: $pens.kit.nib) { ForEach(PenCase.Nib.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
            }
            if let inks = pens.kit.inks {
                VStack(spacing: 6) {
                    Sample(rgb: inks.currentColor, width: inks.currentWidth * (pens.kit.tool == .pen ? pens.kit.nib.breadth : 1)).frame(height: 44).accessibilityHidden(true)
                    Slider(value: Binding(get: { inks.currentWidth }, set: { pens.kit.setWidth($0) }), in: pens.kit.tool == .marker ? 8...40 : 0.5...4) { Text("Stärke") }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: 0) {
                    ForEach(pens.kit.tool == .marker ? Self.markers : Self.colors, id: \.self) { c in
                        Button { pens.kit.setColor(c) } label: { Swatch(rgb: c, isPicked: inks.currentColor == c) }
                    }
                }
                .buttonStyle(.plain)
                ColorPicker("Eigene Farbe", selection: Binding(get: { Color(uiColor: UIColor(rgb: inks.currentColor)) }, set: { pens.kit.setColor(UIColor($0).rgb) }), supportsOpacity: false)
                    .font(.subheadline)
            } else {
                EraserPicker()
                Text(pens.kit.erasesStrokes ? "Ein Tipp nimmt den ganzen Strich weg." : "Nimmt nur weg, was du berührst.").font(.footnote).foregroundStyle(Palette.muted)
            }
            Divider()
            VStack(spacing: 10) {
                if pens.kit.inks != nil { Toggle("Lineal", isOn: $pens.hasRuler) }
                Toggle("Mit dem Finger schreiben", isOn: $fingerWrites)
            }
            .font(.subheadline)
        }
        .padding(18)
        .frame(width: 300)
        .background(Palette.card)
    }

    /// How a stroke with it looks, on paper.
    private struct Sample: View {
        let rgb: UInt32
        let width: Double

        var body: some View {
            Canvas { c, size in
                var p = Path()
                p.move(to: CGPoint(x: 22, y: size.height * 0.62))
                p.addCurve(to: CGPoint(x: size.width - 22, y: size.height * 0.4), control1: CGPoint(x: size.width * 0.35, y: -size.height * 0.35), control2: CGPoint(x: size.width * 0.6, y: size.height * 1.4))
                c.stroke(p, with: .color(Color(uiColor: UIColor(rgb: rgb))), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            .background(Color(uiColor: PaperView.color), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.rule))
        }
    }
}
