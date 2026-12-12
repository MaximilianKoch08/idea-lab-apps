import SwiftUI
import FaecherCore

struct DeadlinesView: View {
    @Environment(Store.self) private var store
    @State private var editing: Deadline?
    @State private var showDone = false
    @State private var showImport = false

    var body: some View {
        NavigationStack {
            List {
                let groups = store.schedule.grouped(store.data.deadlines, now: store.now)
                if groups.isEmpty {
                    ContentUnavailableView {
                        Label("Keine offenen Termine", systemImage: "calendar")
                    } description: {
                        Text("Leg einen Termin an oder hol dir Abgaben und Klausuren aus Moodle oder WebUntis.")
                    } actions: {
                        Button("Kalender verbinden") { showImport = true }
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(groups.map { $0.0 }, id: \.self) { bucket in
                    let items = groups.first { $0.0 == bucket }?.1 ?? []
                    Section {
                        ForEach(items) { d in
                            DeadlineRow(deadline: d, showSubject: true)
                                .contentShape(Rectangle())
                                .onTapGesture { editing = d }
                                .swipeActions(edge: .leading) {
                                    Button { store.toggleDone(d.id) } label: { Label("Erledigt", systemImage: "checkmark") }
                                        .tint(Palette.subject[2])
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) { store.deleteDeadline(d.id) } label: { Label("Löschen", systemImage: "trash") }
                                }
                        }
                    } header: {
                        Text(bucket.title).foregroundStyle(bucket == .overdue ? Palette.alert : Palette.muted)
                    }
                    .listRowBackground(Palette.card)
                }
                if showDone {
                    let done = store.data.deadlines.filter(\.done).sorted { $0.due > $1.due }
                    if !done.isEmpty {
                        Section("Erledigt") {
                            ForEach(done) { d in
                                DeadlineRow(deadline: d, showSubject: true)
                                    .onTapGesture { store.toggleDone(d.id) }
                            }
                        }
                        .listRowBackground(Palette.card)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .navigationTitle("Termine")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(showDone ? "Erledigte ausblenden" : "Erledigte zeigen") { showDone.toggle() }
                        .font(.subheadline)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editing = Deadline(subjectID: store.data.subjects.first?.id, title: "", kind: .abgabe,
                                           due: Calendar.current.date(byAdding: .day, value: 1, to: store.now) ?? store.now)
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Termin anlegen")
                }
            }
            .sheet(item: $editing) { d in EditDeadlineView(deadline: d) }
            .sheet(isPresented: $showImport) { ImportView() }
        }
    }
}

struct DeadlineRow: View {
    @Environment(Store.self) private var store
    let deadline: Deadline
    var showSubject: Bool

    var body: some View {
        let subject = store.data.subject(deadline.subjectID)
        let overdue = store.schedule.isOverdue(deadline, now: store.now)
        HStack(alignment: .top, spacing: 12) {
            Button { store.toggleDone(deadline.id) } label: {
                Image(systemName: deadline.done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(deadline.done ? Palette.muted : Palette.color(subject))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(deadline.done ? "Als offen markieren" : "Als erledigt markieren")
            VStack(alignment: .leading, spacing: 3) {
                Text(deadline.title)
                    .font(.body)
                    .strikethrough(deadline.done)
                    .foregroundStyle(deadline.done ? Palette.muted : Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    if showSubject {
                        Text(subject?.name ?? "Ohne Fach")
                            .foregroundStyle(subject == nil ? Palette.alert : Palette.color(subject))
                            .fontWeight(.medium)
                            .lineLimit(1)
                        Text("·")
                    }
                    Text(deadline.kind.label).lineLimit(1).fixedSize()
                    if deadline.source == .calendar {
                        Image(systemName: "arrow.down.circle").imageScale(.small).accessibilityLabel("aus dem Kalender")
                    }
                }
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                Text("\(store.schedule.shortDate(deadline)) · \(store.schedule.relativeLabel(for: deadline.due, now: store.now))")
                    .font(.footnote.weight(overdue ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(overdue ? Palette.alert : Palette.ink.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

struct EditDeadlineView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var deadline: Deadline
    private let isNew: Bool

    init(deadline: Deadline) {
        _deadline = State(initialValue: deadline)
        isNew = deadline.title.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Was? z. B. Klausur Analysis", text: $deadline.title, axis: .vertical)
                Picker("Fach", selection: $deadline.subjectID) {
                    Text("Ohne Fach").tag(UUID?.none)
                    ForEach(store.data.subjects) { s in Text(s.name).tag(UUID?.some(s.id)) }
                }
                Picker("Art", selection: $deadline.kind) {
                    ForEach(DeadlineKind.allCases, id: \.self) { k in Text(k.label).tag(k) }
                }
                Toggle("Ganztägig", isOn: $deadline.allDay)
                DatePicker("Fällig", selection: $deadline.due,
                           displayedComponents: deadline.allDay ? [.date] : [.date, .hourAndMinute])
                    .environment(\.locale, Locale(identifier: "de_DE"))
                if deadline.source == .calendar {
                    Section {
                        Text("Aus deinem Kalender importiert. Ändert sich der Termin dort, wird er hier beim nächsten Import angepasst.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                if !isNew {
                    Section {
                        Button("Termin löschen", role: .destructive) {
                            store.deleteDeadline(deadline.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Neuer Termin" : "Termin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        if deadline.allDay {
                            deadline.due = Calendar.current.startOfDay(for: deadline.due)
                        }
                        deadline.title = deadline.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.upsert(deadline)
                        dismiss()
                    }
                    .disabled(deadline.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
