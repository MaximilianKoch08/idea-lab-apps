import SwiftUI
import VereinsprotokollCore

struct MeetingListView: View {
    @Environment(Store.self) private var store
    @Binding var path: [Route]
    @State private var showNew = false
    @State private var pendingDelete: Meeting?

    private var upcoming: [Meeting] {
        let startOfToday = Calendar.current.startOfDay(for: store.now)
        return store.data.meetings.filter { $0.date >= startOfToday && $0.recording == nil }.sorted { $0.date < $1.date }
    }

    private var past: [Meeting] {
        let ids = Set(upcoming.map(\.id))
        return store.data.sortedMeetings.filter { !ids.contains($0.id) }
    }

    var body: some View {
        Group {
            if store.data.meetings.isEmpty {
                emptyState
            } else {
                List {
                    if !upcoming.isEmpty {
                        Section("Anstehend") {
                            ForEach(upcoming) { m in row(m) }
                        }
                    }
                    if !past.isEmpty {
                        Section("Protokolle") {
                            ForEach(past) { m in row(m) }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Versammlungen")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    path.append(.settings)
                } label: {
                    Label("Einstellungen", systemImage: "gearshape")
                }
            }
            if !store.data.meetings.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showNew = true
                    } label: {
                        Label("Neue Versammlung", systemImage: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showNew) {
            NewMeetingSheet { id in path.append(.meeting(id)) }
        }
        .confirmationDialog(pendingDelete.map { "\($0.kind.title) vom \(GermanFormat.shortDate($0.date)) löschen?" } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Versammlung und Aufnahme löschen", role: .destructive) {
                if let m = pendingDelete { store.deleteMeeting(m.id) }
                pendingDelete = nil
            }
        } message: {
            Text("Das Protokoll und die Aufnahme sind danach nicht mehr auf diesem iPhone.")
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Noch keine Versammlung")
                    .font(Typo.documentTitle)
                    .foregroundStyle(Palette.ink)
                Text("Legen Sie Ihre nächste Versammlung mit Tagesordnung an, nehmen Sie sie auf dem iPhone auf und bekommen Sie danach das fertige Protokoll zum Unterschreiben.")
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showNew = true
                } label: {
                    Text("Versammlung anlegen")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 6)
                Text("Aufnahme, Abschrift und Protokoll bleiben auf diesem iPhone. Es gibt kein Konto und keinen Server.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .readableColumn(560)
        }
    }

    private func row(_ m: Meeting) -> some View {
        Button {
            path.append(.meeting(m.id))
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(m.kind.title)
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                Text(GermanFormat.longDate(m.date) + (m.beginn.map { ", \($0.text)" } ?? ""))
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                Text(status(m))
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button(role: .destructive) {
                pendingDelete = m
            } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
    }

    private func status(_ m: Meeting) -> String {
        if m.recording == nil && m.agenda.allSatisfy({ $0.notes.isEmpty && $0.resolutions.isEmpty }) {
            return m.agenda.isEmpty ? "Noch keine Tagesordnung" : "Tagesordnung mit \(m.agenda.count) TOPs vorbereitet"
        }
        if m.recording != nil && m.transcriptionState == .keine { return "Aufnahme liegt vor, Abschrift fehlt noch" }
        let open = Pruefung.hinweise(m).filter { $0.schwere == .fehlt }.count
        if open == 0 { return "Protokoll fertig zum Unterschreiben" }
        return open == 1 ? "Protokoll: 1 Angabe fehlt noch" : "Protokoll: \(open) Angaben fehlen noch"
    }
}

/// Kind, date and time; the usual agenda is filled in so nobody starts from a blank page.
struct NewMeetingSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var onCreate: (UUID) -> Void

    @State private var kind: MeetingKind = .mitgliederversammlung
    @State private var date = Date()
    @State private var time = Clock.date(for: ClockTime(hour: 19, minute: 0), on: Date())
    @State private var withTemplate = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Art", selection: $kind) {
                        ForEach(MeetingKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    DatePicker("Datum", selection: $date, displayedComponents: .date)
                    DatePicker("Beginn", selection: $time, displayedComponents: .hourAndMinute)
                }
                Section {
                    Toggle("Übliche Tagesordnung einfügen", isOn: $withTemplate)
                } footer: {
                    Text(withTemplate ? AgendaTemplate.titles(for: kind).joined(separator: " · ") : "Sie legen die TOPs selbst an.")
                }
                if store.settings.vereinName.isEmpty {
                    Section {
                        Text("Tipp: Den Namen Ihres Vereins und die Regeln Ihrer Satzung tragen Sie einmal in den Einstellungen ein. Neue Versammlungen übernehmen sie dann.")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .navigationTitle("Neue Versammlung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anlegen") {
                        let day = Clock.date(for: Clock.time(of: time), on: date)
                        let id = store.addMeeting(kind: kind, date: day, beginn: Clock.time(of: time), withTemplate: withTemplate)
                        dismiss()
                        onCreate(id)
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}
