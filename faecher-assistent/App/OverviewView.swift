import SwiftUI
import FaecherCore

struct OverviewView: View {
    @Environment(Store.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showImport = false
    @State private var showAddSubject = false
    @State private var feedSnapshot: [FeedItem] = []

    private var dateTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE, d. MMMM"
        return f.string(from: store.now)
    }

    private var nextExam: Deadline? {
        store.data.deadlines
            .filter { !$0.done && ($0.kind == .klausur || $0.kind == .test) && $0.due > store.now }
            .min { $0.due < $1.due }
    }

    private var openThisWeek: Int {
        store.data.deadlines.filter {
            let b = store.schedule.bucket(for: $0, now: store.now)
            return !$0.done && (b == .today || b == .tomorrow || b == .thisWeek)
        }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(dateTitle)
                        .font(.system(.largeTitle, design: .serif).weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.top, 8)
                    if store.data.subjects.isEmpty {
                        StartCard(showAddSubject: $showAddSubject, showImport: $showImport)
                            .padding(.top, 20)
                    } else if wide {
                        summary.padding(.top, 6)
                        HStack(alignment: .top, spacing: 28) {
                            VStack(alignment: .leading, spacing: 0) { feed }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            UpcomingColumn()
                                .frame(width: 340, alignment: .leading)
                        }
                    } else {
                        summary.padding(.top, 6)
                        feed
                    }
                }
                .padding(.horizontal, wide ? 32 : 20)
                .padding(.bottom, 32)
                .frame(maxWidth: wide ? 1080 : 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.paper)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showImport = true } label: {
                        Label(store.data.calendarURL == nil ? "Kalender verbinden" : "Kalender", systemImage: "calendar.badge.plus")
                            .labelStyle(.titleAndIcon)
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
            .sheet(isPresented: $showImport) { ImportView() }
            .sheet(isPresented: $showAddSubject) { AddSubjectView() }
            .onAppear { feedSnapshot = store.feed }
            .onDisappear { if store.fixedNow == nil { store.markFeedSeen() } }
            .onChange(of: store.data) { feedSnapshot = store.feed }
        }
    }

    /// iPad: feed on the left, the coming two weeks on the right, instead of one narrow centred column.
    private var wide: Bool { sizeClass == .regular && !store.data.subjects.isEmpty }

    /// One line of text, so it wraps as a sentence instead of as two squeezed columns.
    private var summary: some View {
        var line = openThisWeek == 1 ? "1 Termin diese Woche" : "\(openThisWeek) Termine diese Woche"
        if let e = nextExam {
            let parts = [e.kind.label, store.data.subject(e.subjectID)?.name, store.schedule.relativeLabel(for: e.due, now: store.now)]
            line += " · " + parts.compactMap { $0 }.joined(separator: " ")
        }
        return Text(line)
            .font(.subheadline)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var feed: some View {
        let overdue = feedSnapshot.filter { $0.kind == .overdue }
        let soon = feedSnapshot.filter { $0.kind == .dueSoon }
        let fresh = feedSnapshot.filter { $0.kind == .imported || $0.kind == .noteAdded }

        if !overdue.isEmpty {
            SectionHeader(title: "Überfällig", tint: Palette.alert)
            FeedCard(items: overdue)
        }
        SectionHeader(title: "Die nächsten 3 Tage")
        if soon.isEmpty {
            Text("Nichts fällig in den nächsten 3 Tagen.")
                .font(.subheadline).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            FeedCard(items: soon)
        }
        if !fresh.isEmpty {
            SectionHeader(title: "Neu", trailing: store.data.lastImport.map { "Kalender: " + timeLabel($0) })
            FeedCard(items: fresh)
        }
    }

    private func timeLabel(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: store.now) ? "'heute' HH:mm" : "dd.MM. HH:mm"
        return f.string(from: d)
    }
}

/// Right column on iPad: what is open after the next 3 days (those are in the feed), by week, then a count of the rest.
private struct UpcomingColumn: View {
    @Environment(Store.self) private var store

    var body: some View {
        let afterFeed = store.data.deadlines.filter { store.schedule.dayDistance(from: store.now, to: $0.due) > 3 }
        let groups = store.schedule.grouped(afterFeed, now: store.now)
            .filter { $0.0 != .overdue }
        let near = groups.filter { $0.0 != .later }
        let laterCount = groups.first { $0.0 == .later }?.1.count ?? 0

        VStack(alignment: .leading, spacing: 0) {
            if near.isEmpty {
                SectionHeader(title: "Danach")
                Text("In den zwei Wochen danach ist nichts offen.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 4)
            }
            ForEach(near.map { $0.0 }, id: \.self) { bucket in
                let items = near.first { $0.0 == bucket }?.1 ?? []
                SectionHeader(title: bucket.title, trailing: "\(items.count)")
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, d in
                        if index > 0 { Divider().overlay(Palette.rule).padding(.leading, 48) }
                        AgendaRow(deadline: d)
                    }
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if laterCount > 0 {
                Text(laterCount == 1 ? "Danach noch 1 Termin" : "Danach noch \(laterCount) Termine")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 4)
                    .padding(.top, 12)
            }
        }
    }
}

private struct AgendaRow: View {
    @Environment(Store.self) private var store
    let deadline: Deadline

    var body: some View {
        let subject = store.data.subject(deadline.subjectID)
        HStack(alignment: .top, spacing: 10) {
            SubjectTag(subject: subject, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(deadline.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(deadline.kind.label) · \(store.schedule.shortDate(deadline))")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

private struct FeedCard: View {
    @Environment(Store.self) private var store
    let items: [FeedItem]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().overlay(Palette.rule).padding(.leading, 56) }
                FeedRow(item: item, subject: store.data.subject(item.subjectID))
            }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct FeedRow: View {
    let item: FeedItem
    let subject: Subject?

    private var icon: String? {
        switch item.kind {
        case .imported: return "arrow.down.circle"
        case .noteAdded: return "note.text"
        default: return nil
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SubjectTag(subject: subject)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight(item.kind == .overdue || item.kind == .dueSoon ? .medium : .regular))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    if let icon { Image(systemName: icon).imageScale(.small) }
                    Text(item.detail)
                }
                .font(.footnote)
                .foregroundStyle(item.kind == .overdue ? Palette.alert : Palette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

/// First launch: no subjects yet.
private struct StartCard: View {
    @Environment(Store.self) private var store
    @Binding var showAddSubject: Bool
    @Binding var showImport: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Alle Fristen an einem Ort, und zu jedem Fach ein Assistent, der deine Notizen kennt.")
                .font(.title3)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            step(1, "Fächer anlegen", "Mathe, Deutsch, Englisch … so wie in deinem Stundenplan.")
            step(2, "Kalender verbinden", "Den iCal-Link aus Moodle oder WebUntis einfügen. Abgaben und Klausuren kommen dann von allein.")
            step(3, "Notizen einfügen", "Hefteinträge oder Skripte pro Fach. Daraus beantwortet der Assistent deine Fragen.")
            HStack(spacing: 10) {
                Button { showAddSubject = true } label: {
                    Text("Erstes Fach anlegen").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { store.loadSample() } label: {
                    Text("Beispiel ansehen").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
        .padding(18)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func step(_ n: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.system(.subheadline, design: .monospaced).weight(.bold))
                .foregroundStyle(Palette.accent)
                .frame(width: 18, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Palette.ink)
                Text(text).font(.subheadline).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
