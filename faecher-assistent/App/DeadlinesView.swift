import SwiftUI
import FaecherCore

/// "Termine": the plan of a day or a week with its hours, or the list of everything that is due.
struct DeadlinesView: View {
    @Environment(Store.self) private var store
    /// Empty until somebody picked one.
    @AppStorage("termineAnsicht") private var picked = ""
    /// nil: now.
    @State private var date: Date?
    @State private var editing: Deadline?
    @State private var goneNotice = false
    @State private var showDone = false
    @State private var showImport = false
    @State private var showUnassigned = false
    @State private var isAdding = false
    @State private var showFree = false

    /// Without lessons a day on the iPhone is mostly empty, and what is due says more.
    private var mode: PlanMode { PlanMode(rawValue: picked) ?? (UIDevice.current.userInterfaceIdiom == .pad ? .week : store.hasTimetable ? .day : .list) }
    private func show(_ m: PlanMode) { withAnimation { picked = m.rawValue } }

    private var unassignedCount: Int {
        store.data.deadlines.filter { $0.subjectID == nil && !$0.done }.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Ansicht", selection: Binding(get: { mode }, set: { picked = $0.rawValue })) { ForEach(PlanMode.allCases, id: \.self) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 2)
                if mode == .list {
                    list
                } else {
                    PlanView(mode: mode, date: Binding(get: { date ?? store.now }, set: { date = store.schedule.calendar.isDate($0, inSameDayAs: store.now) ? nil : $0 })) { showImport = true } showDay: { date = $0; show(.day) } showList: { show(.list) }
                }
            }
            .background(Palette.paper)
            .navigationTitle("Termine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if mode == .list {
                        Button(showDone ? "Erledigte ausblenden" : "Erledigte zeigen") { showDone.toggle() }.font(.subheadline)
                    } else {
                        Menu {
                            Button { showImport = true } label: { Label("Kalender verbinden", systemImage: "link") }
                            Button { showFree = true } label: { Label("Freie Tage eintragen", systemImage: "beach.umbrella") }.disabled(store.data.lessons.isEmpty || store.isReadOnly)
                        } label: { Image(systemName: "calendar.badge.clock") }
                        .accessibilityLabel("Kalender und freie Tage")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isAdding = true
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel(mode == .list ? "Termin anlegen" : "Stunde oder Termin anlegen")
                    .disabled(store.isReadOnly)
                }
            }
            .sheet(isPresented: $isAdding) {
                let cal = store.schedule.calendar, hour = min(cal.component(.hour, from: store.now) + 1, 20)
                // In the list tomorrow evening, in the plan the day on the screen.
                if mode == .list { NewEntryView(day: cal.date(byAdding: .day, value: 1, to: store.now) ?? store.now, minute: 18 * 60, only: .deadline) }
                else { NewEntryView(day: date ?? store.now, minute: date == nil ? hour * 60 : 8 * 60) }
            }
            .sheet(isPresented: $showFree) { FreeDaysView() }
            .sheet(item: $editing) { d in EditDeadlineView(deadline: d) }
            .sheet(isPresented: $showImport) { ImportView() }
            .sheet(isPresented: $showUnassigned) { UnassignedView() }
            .onChange(of: store.requestedDay, initial: true) { _, day in
                guard let day else { return }
                store.requestedDay = nil
                date = day
                if mode == .list { show(.day) }
            }
            .onChange(of: store.requestedDeadline, initial: true) { _, id in
                guard let id else { return }
                store.requestedDeadline = nil
                if let d = store.data.deadlines.first(where: { $0.id == id }) {
                    editing = d
                } else {
                    goneNotice = true
                    store.publishWidgetSnapshot()
                }
            }
            .alert("Diesen Termin gibt es nicht mehr.", isPresented: $goneNotice) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Er wurde gelöscht oder ist aus dem Kalender verschwunden. Das Widget zeigt gleich wieder die aktuellen Termine.")
            }
        }
    }

    private var list: some View {
        List {
            let groups = store.schedule.grouped(store.data.deadlines, now: store.now)
            if unassignedCount > 0 && !store.data.subjects.isEmpty {
                Section {
                    Button { showUnassigned = true } label: {
                        HStack {
                            Text(unassignedCount == 1 ? "1 Termin ohne Fach" : "\(unassignedCount) Termine ohne Fach")
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            Text("Zuordnen").foregroundStyle(Palette.accent)
                        }
                        .font(.subheadline)
                    }
                }
            }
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
    }
}

/// Imported events whose name matched no subject: pick one per row, all on one screen.
struct UnassignedView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// Fixed when the sheet opens, so a row stays visible (with its choice) after assigning.
    @State private var ids: [UUID] = []
    /// "Für künftige Importe merken": the event's course name becomes an alias of the chosen subject.
    @State private var remember = false
    /// After remembering: "Dazu 2 weitere Termine aus SK-Q1-Hen."
    @State private var lastNote: String?

    private var anyCourse: Bool {
        ids.contains { id in store.data.deadlines.first { $0.id == id }.flatMap(AppData.courseHint(for:)) != nil }
    }

    /// One line per course still without a subject: "Ordnet auch 3 weitere offene Termine aus „M-LK1“ zu."
    private var preview: String {
        var seen = Set<String>()
        var lines: [String] = []
        for id in ids {
            guard let d = store.data.deadlines.first(where: { $0.id == id }), d.subjectID == nil,
                  let hint = AppData.courseHint(for: d), seen.insert(hint.lowercased()).inserted else { continue }
            let n = store.data.alsoAssignedCount(for: d.id)
            if n == 0 {
                lines.append("Merkt „\(hint)“ beim gewählten Fach.")
            } else {
                let what = n == 1 ? "1 weiteren offenen Termin" : "\(n) weitere offene Termine"
                lines.append("Merkt „\(hint)“ und ordnet auch \(what) daraus zu.")
            }
        }
        return lines.joined(separator: "\n")
    }

    private var toggleFooter: String {
        if let lastNote { return lastNote }
        let intro = "Der Kursname aus dem Kalender wird beim Fach gespeichert, künftige Importe daraus landen von selbst dort. Wählst du danach ein anderes Fach, wird er wieder vergessen."
        let p = preview
        return p.isEmpty ? intro : intro + "\n" + p
    }

    var body: some View {
        NavigationStack {
            List {
                if anyCourse {
                    Section {
                        Toggle("Für künftige Importe merken", isOn: $remember)
                    } footer: {
                        Text(toggleFooter)
                    }
                }
                Section {
                    ForEach(ids, id: \.self) { id in
                        if let d = store.data.deadlines.first(where: { $0.id == id }) {
                            row(d)
                        }
                    }
                } footer: {
                    Text("Deine Wahl bleibt, auch wenn der Kalender neu geladen wird.")
                }
            }
            .navigationTitle("Ohne Fach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .onAppear {
                ids = store.data.deadlines.filter { $0.subjectID == nil && !$0.done }.sorted { $0.due < $1.due }.map(\.id)
            }
        }
    }

    private func row(_ d: Deadline) -> some View {
        let binding = Binding<UUID?>(
            get: { store.data.deadlines.first { $0.id == d.id }?.subjectID },
            set: { newValue in
                let course = AppData.courseHint(for: d)
                let others = store.assign(d.id, to: newValue, remember: remember)
                lastNote = nil
                if remember, newValue != nil, let course {
                    lastNote = others == 0 ? "„\(course)“ gemerkt."
                        : others == 1 ? "„\(course)“ gemerkt. 1 weiterer Termin daraus ist jetzt auch zugeordnet."
                        : "„\(course)“ gemerkt. \(others) weitere Termine daraus sind jetzt auch zugeordnet."
                }
            })
        let course = AppData.courseHint(for: d)
        return VStack(alignment: .leading, spacing: 4) {
            Text(d.title).font(.body).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let course {
                Text(course).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            HStack {
                Text("\(d.kind.label) · \(store.schedule.shortDate(d))")
                    .font(.footnote).monospacedDigit().foregroundStyle(Palette.muted)
                Spacer()
                Picker("Fach", selection: binding) {
                    Text("Fach wählen").tag(UUID?.none)
                    ForEach(store.data.subjects) { s in Text(s.name).tag(UUID?.some(s.id)) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        }
        .padding(.vertical, 2)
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
                DeadlineFields(deadline: $deadline)
                if deadline.source == .calendar {
                    Section {
                        Text("Aus deinem Kalender importiert. Ändert sich der Termin dort, wird er hier beim nächsten Import angepasst.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                if !isNew {
                    Section { Toggle("Erledigt", isOn: $deadline.done) }
                    Section {
                        Button("Termin löschen", role: .destructive) {
                            store.deleteDeadline(deadline.id)
                            dismiss()
                        }
                    }
                }
            }
            .paperForm()
            .navigationTitle(isNew ? "Neuer Termin" : "Termin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        store.upsert(deadline.tidied)
                        dismiss()
                    }
                    .disabled(deadline.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

extension Deadline {
    /// As it is kept: a whole day begins at midnight, an end comes after the beginning.
    var tidied: Deadline {
        var d = self
        if d.allDay { (d.due, d.end) = (Calendar.current.startOfDay(for: d.due), nil) }
        if let end = d.end, end <= d.due { d.end = nil }
        d.title = d.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return d
    }
}

struct DeadlineFields: View {
    @Environment(Store.self) private var store
    @Binding var deadline: Deadline

    private var hasEnd: Binding<Bool> {
        Binding(get: { deadline.end != nil }, set: { deadline.end = $0 ? deadline.due.addingTimeInterval(deadline.kind == .klausur ? 5400 : 3600) : nil })
    }

    var body: some View {
        Section {
            TextField("Was? z. B. Klausur Analysis", text: $deadline.title, axis: .vertical)
            Picker("Fach", selection: $deadline.subjectID) {
                Text("Ohne Fach").tag(UUID?.none)
                ForEach(store.data.subjects) { s in Text(s.name).tag(UUID?.some(s.id)) }
            }
            Picker("Art", selection: $deadline.kind) {
                ForEach(DeadlineKind.allCases, id: \.self) { k in Text(k.label).tag(k) }
            }
        }
        Section {
            Toggle("Ganztägig", isOn: $deadline.allDay)
            DatePicker(deadline.end == nil || deadline.allDay ? "Fällig" : "Beginn", selection: Binding(get: { deadline.due }, set: { new in
                // The end moves along.
                deadline.end = deadline.end.map { new.addingTimeInterval($0.timeIntervalSince(deadline.due)) }
                deadline.due = new
            }), displayedComponents: deadline.allDay ? [.date] : [.date, .hourAndMinute])
            if !deadline.allDay {
                Toggle("Mit Ende", isOn: hasEnd)
                if let end = deadline.end {
                    DatePicker("Ende", selection: Binding(get: { end }, set: { deadline.end = $0 }), in: deadline.due..., displayedComponents: .hourAndMinute)
                }
            }
        }
        .environment(\.locale, Locale(identifier: "de_DE"))
    }
}
