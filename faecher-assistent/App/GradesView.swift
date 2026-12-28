import SwiftUI
import FaecherCore

/// "Noten" part of a subject page: Halbjahr, its average, the grades and the weighting.
struct GradesView: View {
    @Environment(Store.self) private var store
    let subject: Subject
    @Binding var halbjahr: Halbjahr
    @Binding var editing: Grade?

    var body: some View {
        let match: Subject? = store.data.subjects.first(where: { $0.id == subject.id })
        let current = match ?? subject
        let grades = GradeBook.grades(store.data, subjectID: subject.id, halbjahr: halbjahr)
        let average = GradeBook.average(store.data, subject: current, halbjahr: halbjahr)
        let scheme = store.data.halbjahrScheme
        List {
            Section {
                Picker("Halbjahr", selection: $halbjahr) {
                    ForEach(GradeBook.pickableHalbjahre(store.data, selected: halbjahr), id: \.self) { h in
                        Text(scheme.label(h)).tag(h)
                    }
                }
                .pickerStyle(.menu)
                .tint(Palette.ink)
                if let average {
                    AverageRow(average: average, sides: GradeBook.sides(grades))
                }
            }
            .listRowBackground(Palette.card)

            if let average, halbjahr == GradeBook.currentHalbjahr(store.data),
               GradeBook.examGoal(store.data, subject: current, halbjahr: halbjahr, goal: average.points) != nil {
                Section {
                    ExamGoalRow(subject: current, halbjahr: halbjahr, average: average)
                } header: {
                    Text("Nächste Klausur")
                }
                .listRowBackground(Palette.card)
            }

            Section {
                if grades.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Noch keine Noten in \(scheme.label(halbjahr)).").font(.headline).foregroundStyle(Palette.ink)
                        Button("Note eintragen") { editing = newGrade() }
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.vertical, 6)
                }
                ForEach(grades) { g in
                    GradeRow(grade: g)
                        .contentShape(Rectangle())
                        .onTapGesture { editing = g }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { store.deleteGrade(g.id) } label: { Label("Löschen", systemImage: "trash") }
                        }
                }
            } header: {
                if !grades.isEmpty { Text(grades.count == 1 ? "1 Note" : "\(grades.count) Noten") }
            }
            .listRowBackground(Palette.card)

            Section {
                WeightRow(subject: current)
            } footer: {
                Text("Gilt für alle Halbjahre in \(current.name). Gibt es nur Klausuren oder nur mündliche und sonstige Noten, zählen diese allein.")
            }
            .listRowBackground(Palette.card)

            Section {
                LandRow()
            } footer: {
                Text(Bundesland.pickerFooter(store.data.bundesland))
            }
            .listRowBackground(Palette.card)
        }
        .scrollContentBackground(.hidden)
    }

    private func newGrade() -> Grade {
        GradeBook.newGrade(for: subject.id, halbjahr: halbjahr, in: store.data, now: store.now)
    }
}

/// "Was brauche ich?": pick a Halbjahr result, see what the next Klausur has to bring.
private struct ExamGoalRow: View {
    @Environment(Store.self) private var store
    let subject: Subject
    let halbjahr: Halbjahr
    let average: GradeAverage
    /// nil until the student changes it: then one point better than now.
    @State private var picked: Int?

    var body: some View {
        let goal = picked ?? min(average.points + 1, GradeScale.range.upperBound)
        let result = GradeBook.examGoal(store.data, subject: subject, halbjahr: halbjahr, goal: goal)
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: Binding(get: { goal }, set: { picked = $0 }), in: 1...GradeScale.range.upperBound) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ziel: \(goal) \(goal == 1 ? "Punkt" : "Punkte")")
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                    Text("im Halbjahr \(store.data.halbjahrScheme.label(halbjahr))")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            }
            if let result {
                Text(GradeBook.examGoalText(result))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}

/// "Bundesland": names the Halbjahre for every subject (a row of its own so `GradesView.body` stays quick to
/// type-check).
private struct LandRow: View {
    @Environment(Store.self) private var store

    var body: some View {
        let selection = Binding<Bundesland?>(get: { store.data.bundesland }, set: { store.setBundesland($0) })
        Picker("Bundesland", selection: selection) {
            Text("Nicht gewählt").tag(Bundesland?.none)
            ForEach(Bundesland.allCases) { land in
                Text(land.name).tag(Bundesland?.some(land))
            }
        }
        .pickerStyle(.menu)
        .tint(Palette.ink)
    }
}

/// The Halbjahr result: rounded points big, the school grade and the exact average small.
private struct AverageRow: View {
    let average: GradeAverage
    let sides: (written: Double?, other: Double?)

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("\(average.points)")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .frame(minWidth: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text("Punkte · Note \(average.note)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// "Schnitt 9,7 · Klausuren 9 · Mündlich/Sonstige 10,3"
    private var detail: String {
        var parts = ["Schnitt \(GradeScale.format(average.exact))"]
        if let w = sides.written { parts.append("Klausuren \(GradeScale.format(w))") }
        if let o = sides.other { parts.append("Mündlich/Sonstige \(GradeScale.format(o))") }
        return parts.joined(separator: " · ")
    }
}

private struct GradeRow: View {
    @Environment(Store.self) private var store
    let grade: Grade

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("\(grade.points)")
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .frame(width: 40, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(grade.title.isEmpty ? grade.kind.label : grade.title)
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                Text(meta)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    /// "Klausur · 02.11.2026 · Note 3+" (the kind only when the title doesn't already show it).
    private var meta: String {
        var parts: [String] = []
        if !grade.title.isEmpty { parts.append(grade.kind.label) }
        parts.append(gradeDate(grade.date, calendar: store.schedule.calendar))
        parts.append("Note \(GradeScale.note(for: grade.points))")
        return parts.joined(separator: " · ")
    }
}

/// "14.11.2026"
func gradeDate(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.day, .month, .year], from: date)
    let d = c.day ?? 1, m = c.month ?? 1
    return "\(d < 10 ? "0" : "")\(d).\(m < 10 ? "0" : "")\(m).\(c.year ?? 0)"
}

/// Klausuren against mündlich and sonstige, as teachers announce it: 1:1, 2:1, … or only one side.
private struct WeightRow: View {
    @Environment(Store.self) private var store
    let subject: Subject

    var body: some View {
        let selection = Binding<GradeWeighting>(
            get: { GradeBook.weighting(subject) },
            set: { store.setWeighting(subject.id, $0) })
        Picker(selection: selection) {
            ForEach(GradeWeighting.allCases, id: \.self) { w in Text(w.label).tag(w) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Gewichtung").foregroundStyle(Palette.ink)
                Text("Klausuren : mündlich und sonstige")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .pickerStyle(.menu)
        .tint(Palette.ink)
    }
}

/// "Note eintragen": points 0 to 15 with the school grade shown live, kind, title, date, Halbjahr.
struct GradeEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var grade: Grade
    private let isNew: Bool

    init(grade: Grade, isNew: Bool) {
        _grade = State(initialValue: grade)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(grade.points)")
                            .font(.system(size: 48, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                        Text(grade.points == 1 ? "Punkt" : "Punkte")
                            .font(.headline)
                            .foregroundStyle(Palette.muted)
                        Spacer()
                        Text("Note \(GradeScale.note(for: grade.points))")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                    }
                    .accessibilityElement(children: .combine)
                    Picker("Punkte", selection: $grade.points) {
                        ForEach(Array(GradeScale.range.reversed()), id: \.self) { p in
                            Text("\(p)  (\(GradeScale.note(for: p)))").monospacedDigit().tag(p)
                        }
                    }
                    .pickerStyle(.wheel)
                    .frame(height: 130)
                }
                Section {
                    Picker("Art", selection: $grade.kind) {
                        ForEach(GradeKind.allCases, id: \.self) { k in Text(k.label).tag(k) }
                    }
                    .pickerStyle(.segmented)
                    TextField(titlePrompt, text: $grade.title)
                    DatePicker("Datum", selection: $grade.date, displayedComponents: [.date])
                        .environment(\.locale, Locale(identifier: "de_DE"))
                    Picker("Halbjahr", selection: $grade.halbjahr) {
                        ForEach(GradeBook.pickableHalbjahre(store.data, selected: grade.halbjahr), id: \.self) { h in
                            Text(store.data.halbjahrScheme.label(h)).tag(h)
                        }
                    }
                    .onChange(of: grade.halbjahr) { _, h in
                        // A new grade moved to another Halbjahr gets a date inside it.
                        if isNew { grade.date = GradeBook.defaultDate(for: h, in: store.data, now: store.now) }
                    }
                } footer: {
                    if grade.kind == .sonstige {
                        Text("Sonstige: Referat, Test, Protokoll, Hausaufgabenüberprüfung. Zählt zusammen mit „Mündlich“.")
                    }
                }
                if !isNew {
                    Section {
                        Button("Note löschen", role: .destructive) {
                            store.deleteGrade(grade.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Note eintragen" : "Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        grade.title = grade.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.upsert(grade)
                        dismiss()
                    }
                }
            }
        }
    }

    private var titlePrompt: String {
        switch grade.kind {
        case .klausur: return "Titel (optional), z. B. 2. Klausur"
        case .muendlich: return "Titel (optional), z. B. 1. Quartal"
        case .sonstige: return "Titel (optional), z. B. Referat Romantik"
        }
    }
}
