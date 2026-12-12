import WidgetKit
import SwiftUI
import FaecherCore

struct DeadlinesEntry: TimelineEntry {
    let date: Date
    /// nil when the shared container is missing or the app has not written anything yet.
    let snapshot: WidgetSnapshot?
}

enum SnapshotFile {
    static func read() -> WidgetSnapshot? {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroup),
              let data = try? Data(contentsOf: dir.appendingPathComponent(WidgetSnapshot.fileName)) else { return nil }
        return WidgetSnapshot.decode(data)
    }

    /// Shown in the widget gallery before the app has written real data.
    static func preview(now: Date) -> WidgetSnapshot {
        WidgetSnapshot.make(from: SampleData.make(now: now), now: now)
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> DeadlinesEntry {
        DeadlinesEntry(date: Date(), snapshot: SnapshotFile.preview(now: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (DeadlinesEntry) -> Void) {
        let now = Date()
        var snap = SnapshotFile.read()
        if context.isPreview, snap?.items.isEmpty ?? true { snap = SnapshotFile.preview(now: now) }
        completion(DeadlinesEntry(date: now, snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DeadlinesEntry>) -> Void) {
        let now = Date()
        let snap = SnapshotFile.read()
        var entries = [DeadlinesEntry(date: now, snapshot: snap)]
        for d in snap?.changeDates(after: now) ?? [] {
            entries.append(DeadlinesEntry(date: d, snapshot: snap))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct DeadlinesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NaechsteFristen", provider: Provider()) { entry in
            DeadlinesWidgetView(entry: entry)
                .containerBackground(for: .widget) { Palette.paper }
        }
        .configurationDisplayName("Nächste Fristen")
        .description("Deine nächsten drei offenen Termine.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

@main
struct FaecherWidgetBundle: WidgetBundle {
    var body: some Widget {
        DeadlinesWidget()
    }
}

struct DeadlinesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DeadlinesEntry
    private let schedule = Schedule()

    private var selection: WidgetSnapshot.Selection? {
        entry.snapshot?.selection(now: entry.date, limit: family == .accessoryRectangular ? 1 : 3)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: lockScreen
            case .systemSmall: small
            default: medium
            }
        }
        // Small and lock screen are one tap target: open the first deadline shown. Medium rows have their own links.
        .widgetURL(family == .systemMedium ? nil : selection?.items.first.map { DeepLink.deadline($0.id) })
    }

    // MARK: Empty state

    /// Says plainly why nothing is listed.
    private var emptyText: String {
        guard let snap = entry.snapshot else { return "Öffne die App einmal, dann stehen hier deine Termine." }
        if !snap.hasAnyDeadline { return snap.hasSubjects ? "Noch keine Termine eingetragen." : "Noch nichts eingetragen." }
        return "Nichts offen."
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            header(trailing: nil)
            Spacer(minLength: 0)
            Text(emptyText)
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(trailing: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("ALS NÄCHSTES")
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(Palette.muted)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).font(.caption2).foregroundStyle(Palette.muted)
            }
        }
    }

    private func isOverdue(_ i: WidgetSnapshot.Item) -> Bool {
        i.allDay ? schedule.dayDistance(from: entry.date, to: i.due) < 0 : i.due < entry.date
    }

    private func relative(_ i: WidgetSnapshot.Item) -> String {
        schedule.relativeLabel(for: i.due, now: entry.date)
    }

    private func color(_ i: WidgetSnapshot.Item) -> Color {
        guard let c = i.colorIndex else { return Palette.muted }
        return Palette.subject[((c % Palette.subject.count) + Palette.subject.count) % Palette.subject.count]
    }

    // MARK: Small

    @ViewBuilder private var small: some View {
        if let sel = selection, !sel.items.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                header(trailing: nil)
                ForEach(sel.items) { i in
                    HStack(alignment: .top, spacing: 7) {
                        RoundedRectangle(cornerRadius: 1.5).fill(color(i)).frame(width: 3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(i.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Text("\(i.kind.label) · \(relative(i))")
                                .font(.caption2)
                                .foregroundStyle(isOverdue(i) ? Palette.alert : Palette.muted)
                                .lineLimit(1)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            empty
        }
    }

    // MARK: Medium

    @ViewBuilder private var medium: some View {
        if let sel = selection, !sel.items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header(trailing: sel.moreCount > 0 ? "\(sel.moreCount) weitere" : nil)
                    .padding(.bottom, 6)
                ForEach(Array(sel.items.enumerated()), id: \.element.id) { index, i in
                    if index > 0 { Rectangle().fill(Palette.rule).frame(height: 0.5).padding(.leading, 34) }
                    Link(destination: DeepLink.deadline(i.id)) {
                    HStack(spacing: 10) {
                        Text(i.subjectShort ?? "–")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(color(i), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(i.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Text("\(i.subjectName ?? "Ohne Fach") · \(i.kind.label)")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(relative(i))
                            .font(.caption.weight(isOverdue(i) ? .semibold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(isOverdue(i) ? Palette.alert : Palette.ink)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.vertical, 5)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            empty
        }
    }

    // MARK: Lock screen

    @ViewBuilder private var lockScreen: some View {
        if let i = selection?.items.first {
            VStack(alignment: .leading, spacing: 0) {
                Text([i.subjectShort, i.kind.label].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
                    .widgetAccentable()
                Text(i.title).font(.headline).lineLimit(1)
                Text(relative(i)).font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text("Fächer").font(.caption.weight(.semibold)).widgetAccentable()
                Text(entry.snapshot == nil ? "App einmal öffnen" : "Nichts offen").font(.headline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
