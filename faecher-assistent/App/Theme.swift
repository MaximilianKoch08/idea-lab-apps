import SwiftUI
import UIKit
import FaecherCore

private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    func c(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    return Color(UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
}

/// Planner-paper look: warm paper, dark ink, one muted colour per subject.
enum Palette {
    static let paper = dyn(0xF5F2EA, 0x161514)
    static let card = dyn(0xFFFDF8, 0x211F1D)
    static let ink = dyn(0x1E1D1B, 0xECE8DF)
    static let muted = dyn(0x6F6A61, 0x9E988D)
    static let rule = dyn(0xE2DDD1, 0x34312C)
    static let alert = dyn(0xB3261E, 0xF2867D)
    static let accent = dyn(0x2F4A7A, 0x9DB6E6)

    static let subject: [Color] = [
        dyn(0x2F4A7A, 0x8FA9DB), // ink blue
        dyn(0xA23B2A, 0xE38F7E), // brick
        dyn(0x5E6B2E, 0xB4C27A), // olive
        dyn(0x1F6F6B, 0x7CC7C1), // teal
        dyn(0xA8741A, 0xE2B666), // ochre
        dyn(0x6B3E6E, 0xC79BCB), // plum
        dyn(0x4A5560, 0xA9B4BF), // slate
        dyn(0x8A4B24, 0xD39B74), // rust
    ]

    static func color(_ s: Subject?) -> Color {
        guard let s else { return muted }
        return subject[((s.colorIndex % subject.count) + subject.count) % subject.count]
    }
}

/// The short subject code in a coloured box, like a tab in a ring binder.
struct SubjectTag: View {
    let subject: Subject?
    var size: CGFloat = 30

    var body: some View {
        Text(subject?.short ?? "–")
            .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Palette.color(subject), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .accessibilityLabel(subject?.name ?? "Ohne Fach")
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String? = nil
    var tint: Color = Palette.muted

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(tint)
            Spacer()
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }
}

extension DeadlineKind {
    var symbol: String {
        switch self {
        case .klausur: return "pencil.line"
        case .test: return "checklist"
        case .abgabe: return "tray.and.arrow.up"
        case .referat: return "person.wave.2"
        case .hausaufgabe: return "book"
        case .sonstiges: return "calendar"
        }
    }
}

extension View {
    /// Small text that is still easy to hit.
    func touchHeight(_ height: CGFloat = 44) -> some View { frame(minHeight: height).contentShape(Rectangle()) }
}
