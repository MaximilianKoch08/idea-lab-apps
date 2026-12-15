import SwiftUI
import VereinsprotokollCore

/// Stammdaten of a meeting: kind, date, place, times, people, attendance, invitation, the Satzung's quorum rule.
struct MeetingEditorView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// A working copy; written back on "Fertig".
    @State private var m: Meeting

    init(meeting: Meeting) {
        _m = State(initialValue: meeting)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Versammlung") {
                    Picker("Art", selection: $m.kind) {
                        ForEach(MeetingKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField("Name des Vereins", text: $m.vereinName)
                        .textInputAutocapitalization(.words)
                    DatePicker("Datum", selection: $m.date, displayedComponents: .date)
                    TextField("Ort, z. B. Vereinsheim, Am Mühlbach 12", text: $m.ort, axis: .vertical)
                }

                Section("Uhrzeit") {
                    OptionalTimeRow(title: "Beginn", time: $m.beginn, day: m.date)
                    OptionalTimeRow(title: "Ende", time: $m.ende, day: m.date, suggestion: m.suggestedEnde)
                }

                Section("Personen") {
                    LabeledField(label: m.kind.leitungLabel, placeholder: "Name", text: $m.versammlungsleitung)
                    LabeledField(label: "Protokollführung", placeholder: "Name", text: $m.protokollfuehrung)
                }

                Section {
                    NumberRow(title: m.kind.membersLabel, value: $m.mitgliederGesamt)
                    NumberRow(title: "Davon anwesend", value: $m.anwesend)
                    NumberRow(title: "Gäste", value: $m.gaesteAnzahl)
                    TextField("Gäste, z. B. Herr Brandt, Bezirksverband", text: $m.gaesteNamen, axis: .vertical)
                } header: {
                    Text("Anwesenheit")
                } footer: {
                    let q = Quorum.evaluate(m)
                    Text(q.status == .beschlussfaehig ? q.sentence : "\(q.sentence) \(q.detail)")
                }

                Section {
                    Picker("Form- und fristgerecht", selection: $m.einladung.ordnungsgemaess) {
                        Text("Nicht festgehalten").tag(Bool?.none)
                        Text("Ja").tag(Bool?.some(true))
                        Text("Nein").tag(Bool?.some(false))
                    }
                    OptionalDateRow(title: "Eingeladen am", date: $m.einladung.date, fallback: m.date)
                } header: {
                    Text("Einladung")
                } footer: {
                    Text("Frist und Form der Einladung stehen in Ihrer Satzung, oft zwei bis vier Wochen schriftlich oder per E-Mail.")
                }

                Section {
                    QuorumPicker(rule: $m.rules.quorum)
                    Picker("Satzungsänderung", selection: $m.rules.satzungsaenderung.requirement) {
                        ForEach(MajorityRequirement.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Satzung für diese Versammlung")
                } footer: {
                    Text("Übernommen aus den Einstellungen, als die Versammlung angelegt wurde. Weitere Regeln stellen Sie in den Einstellungen ein.")
                }
            }
            .navigationTitle("Angaben")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: m.kind) { old, new in
                // Board and member meetings have different quorum rules in most Satzungen.
                if old.isBoardMeeting != new.isBoardMeeting { m.rules = store.settings.rules(for: new) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        // Only the fields of this form, so a transcription finishing meanwhile is not overwritten.
                        let e = m
                        store.edit(e.id, immediately: true) { s in
                            s.kind = e.kind; s.vereinName = e.vereinName; s.date = e.date; s.ort = e.ort
                            s.beginn = e.beginn; s.ende = e.ende
                            s.versammlungsleitung = e.versammlungsleitung; s.protokollfuehrung = e.protokollfuehrung
                            s.mitgliederGesamt = e.mitgliederGesamt; s.anwesend = e.anwesend
                            s.gaesteAnzahl = e.gaesteAnzahl; s.gaesteNamen = e.gaesteNamen
                            s.einladung = e.einladung; s.rules = e.rules
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Edits the agenda before (or after) the meeting: rename, reorder, add, remove.
struct AgendaEditorView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let meetingID: UUID
    @State private var items: [AgendaItem]
    @State private var newTitle = ""
    @FocusState private var addFocused: Bool

    init(meeting: Meeting) {
        meetingID = meeting.id
        _items = State(initialValue: meeting.agenda)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($items) { $item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(item.number)")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(Palette.muted)
                                .frame(width: 22, alignment: .trailing)
                            TextField("Titel", text: $item.title, axis: .vertical)
                        }
                    }
                    .onMove { from, to in
                        items.move(fromOffsets: from, toOffset: to)
                        renumber()
                    }
                    .onDelete { offsets in
                        items.remove(atOffsets: offsets)
                        renumber()
                    }
                } footer: {
                    if items.contains(where: { !$0.resolutions.isEmpty || !$0.notes.isEmpty }) {
                        Text("Beim Löschen eines TOPs gehen seine Notizen und Beschlüsse mit verloren.")
                    }
                }

                Section("Neuer TOP") {
                    HStack {
                        TextField("z. B. Anschaffung eines Rasenmähers", text: $newTitle)
                            .focused($addFocused)
                            .onSubmit(add)
                        Button("Hinzufügen", action: add)
                            .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Tagesordnung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        add()
                        store.edit(meetingID, immediately: true) { m in
                            m.agenda = items.filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }
                            m.renumberAgenda()
                        }
                        dismiss()
                    }
                }
            }
        }
    }

    private func add() {
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        items.append(AgendaItem(number: items.count + 1, title: t))
        newTitle = ""
        addFocused = true
    }

    private func renumber() {
        for i in items.indices { items[i].number = i + 1 }
    }
}

// MARK: - Small form rows

struct LabeledField: View {
    let label: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Palette.muted)
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.words)
        }
    }
}

/// A count that may be unknown: empty field = not recorded.
struct NumberRow: View {
    let title: String
    @Binding var value: Int?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("–", value: $value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 90)
                .monospacedDigit()
        }
    }
}

struct OptionalTimeRow: View {
    let title: String
    @Binding var time: ClockTime?
    let day: Date
    var suggestion: ClockTime? = nil

    var body: some View {
        if let t = time {
            HStack {
                DatePicker(title, selection: Binding(get: { Clock.date(for: t, on: day) },
                                                     set: { time = Clock.time(of: $0) }),
                           displayedComponents: .hourAndMinute)
                Button {
                    time = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) entfernen")
            }
        } else {
            HStack {
                Text(title)
                Spacer()
                if let suggestion {
                    Button("\(suggestion.text) (aus Aufnahme)") { time = suggestion }
                } else {
                    Button("Eintragen") { time = Clock.time(of: Date()) }
                }
            }
        }
    }
}

struct OptionalDateRow: View {
    let title: String
    @Binding var date: Date?
    let fallback: Date

    var body: some View {
        if let d = date {
            HStack {
                DatePicker(title, selection: Binding(get: { d }, set: { date = $0 }), displayedComponents: .date)
                Button {
                    date = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) entfernen")
            }
        } else {
            HStack {
                Text(title)
                Spacer()
                Button("Eintragen") {
                    date = Calendar.current.date(byAdding: .day, value: -21, to: fallback) ?? fallback
                }
            }
        }
    }
}

struct QuorumPicker: View {
    @Binding var rule: QuorumRule

    var body: some View {
        Picker("Beschlussfähig", selection: $rule.kind) {
            ForEach(QuorumKind.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .onChange(of: rule.kind) { _, kind in
            // Sensible starting values instead of 0.
            if kind == .mindestanzahl && rule.value < 1 { rule.value = 7 }
            if kind == .prozent && (rule.value < 1 || rule.value > 100) { rule.value = 25 }
        }
        switch rule.kind {
        case .mindestanzahl:
            Stepper("Mindestens \(rule.value) Anwesende", value: $rule.value, in: 1...2000)
        case .prozent:
            Stepper("Mindestens \(rule.value) % der Mitglieder", value: $rule.value, in: 1...100)
        case .nichtFestgelegt:
            Text("Bitte die Regel aus Ihrer Satzung eintragen. Bis dahin kann die App die Beschlussfähigkeit nicht feststellen.")
                .font(.footnote)
                .foregroundStyle(Palette.warning)
        case .keine, .mehrAlsHaelfte:
            EmptyView()
        }
    }
}
