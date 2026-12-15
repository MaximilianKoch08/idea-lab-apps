import SwiftUI
import UIKit
import VereinsprotokollCore

private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? uiColor(dark) : uiColor(light) })
}

func uiColor(_ hex: UInt32) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Office paper and ink, one deep green as the only accent. Red only for the recording dot and real problems.
enum Palette {
    static let accent = dyn(0x2E5A45, 0x86BFA0)
    static let ink = dyn(0x1D1F1E, 0xE8E7E3)
    static let muted = dyn(0x666A68, 0x9EA29F)
    static let rule = dyn(0xDCDAD3, 0x3A3C3B)
    /// The sheet of the protocol preview.
    static let sheet = dyn(0xFFFEFB, 0x1E201F)
    static let sheetEdge = dyn(0xD9D6CC, 0x3A3C3B)
    static let recording = dyn(0xB3261E, 0xF2786F)
    static let warning = dyn(0x9A5B13, 0xE3B26B)
}

enum Typo {
    /// Body text of the protocol.
    static let document = Font.system(.body, design: .serif)
    static let documentTitle = Font.system(.title2, design: .serif).weight(.semibold)
    static let documentHeading = Font.system(.headline, design: .serif)
    static let caption = Font.caption.weight(.semibold)
}

extension View {
    /// Readable column on iPad, full width on iPhone.
    func readableColumn(_ width: CGFloat = 700) -> some View {
        frame(maxWidth: width, alignment: .leading).frame(maxWidth: .infinity)
    }
}

/// Small uppercase label above a group of content.
struct Eyebrow: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(Palette.muted)
    }
}

enum Clock {
    /// A `Date` on the given day at the given time, for DatePickers. Without a time: 19:00.
    static func date(for time: ClockTime?, on day: Date) -> Date {
        let t = time ?? ClockTime(hour: 19, minute: 0)
        return Calendar.current.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: day) ?? day
    }

    static func time(of date: Date) -> ClockTime {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return ClockTime(hour: c.hour ?? 0, minute: c.minute ?? 0)
    }
}
