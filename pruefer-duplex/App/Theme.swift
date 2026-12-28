import SwiftUI

/// Two sides of one table. The examiner's side is dark, the candidate's side is light, and the edge between them
/// moves: whoever has the floor has the room. When the examiner cuts in, their side turns red and comes down.
enum Side {
    static let examiner = Color(light: 0x17211E, dark: 0x2C3E37)
    static let onExaminer = Color(light: 0xF1F4F0, dark: 0xF1F4F0)
    static let onExaminerDim = Color(light: 0xA9B5AF, dark: 0xBAC7C0)
    static let cut = Color(light: 0xA3231F, dark: 0xA82621)
    static let candidate = Color(light: 0xE6E9E4, dark: 0x0D1210)
    static let onCandidate = Color(light: 0x17211E, dark: 0xE4E8E3)
    static let onCandidateDim = Color(light: 0x4E5954, dark: 0x9AA59F)
    static let rule = Color(light: 0xBCC4BD, dark: 0x303A36)
    static let warning = Color(light: 0xA3231F, dark: 0xF08A80)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        func c(_ v: UInt32) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
    }
}

extension Font {
    /// The examiner speaks in serif, everything else is the system face.
    static func examiner(_ style: Font.TextStyle) -> Font { .system(style, design: .serif) }
}

/// Square, full width, at least 52 points high.
struct TableButton: ButtonStyle {
    enum Kind { case ink, outline, onDark }
    var kind = Kind.ink
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 12)
            .foregroundStyle(kind == .ink ? Side.candidate : kind == .onDark ? Side.examiner : Side.onCandidate)
            .background(kind == .ink ? Side.onCandidate : kind == .onDark ? Side.onExaminer : Color.clear)
            .overlay { if kind == .outline { Rectangle().strokeBorder(Side.onCandidate, lineWidth: 1.5) } }
            .opacity(enabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
            .contentShape(Rectangle())
    }
}

struct Rule: View { var body: some View { Side.rule.frame(height: 1).accessibilityHidden(true) } }

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.title3.weight(.bold)).foregroundStyle(Side.onCandidate)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 28).padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }
}
