import SwiftUI
import UIKit
import WohnflaecheCore

private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? uiColor(dark) : uiColor(light) })
}

func uiColor(_ hex: UInt32) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Drafting-table look: plan paper, graphite ink, one blueprint blue, terracotta only for a real problem.
enum Palette {
    static let paper = dyn(0xF4F3EF, 0x141517)
    static let card = dyn(0xFFFFFF, 0x1E1F22)
    static let ink = dyn(0x1C1D1F, 0xE9E8E4)
    static let muted = dyn(0x6C6E72, 0x9A9CA1)
    static let rule = dyn(0xDEDCD5, 0x34363A)
    static let accent = dyn(0x2B5583, 0x8DB3DF)
    static let warning = dyn(0xB2472B, 0xE8896E)
    static let slope = dyn(0xD9E3EE, 0x2A3644)
    static let slopeLow = dyn(0xAFC2D6, 0x3D5068)
}

enum Typo {
    static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .serif) }
    static let title = Font.system(.title2, design: .serif).weight(.semibold)
    static let heading = Font.system(.headline, design: .serif)
}

struct SectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.9)
                .foregroundStyle(Palette.muted)
            Spacer()
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(Palette.muted)
            }
        }
        .padding(.top, 22)
        .padding(.bottom, 6)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.rule, lineWidth: 0.5))
    }
}

extension View {
    /// Readable column on iPad, full width on iPhone.
    func readableColumn() -> some View {
        frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
    }
}

extension RoomKind {
    var symbol: String {
        switch group {
        case .innen: return self == .bad ? "shower" : (self == .kueche ? "fork.knife" : "square.split.bottomrightquarter")
        case .geschlossen: return "sun.max"
        case .aussen: return "sun.horizon"
        case .zubehoer: return "shippingbox"
        }
    }
}
