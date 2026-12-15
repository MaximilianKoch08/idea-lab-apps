import SwiftUI
import VereinsprotokollCore

/// Checks and edits one resolution: motion, kind, votes, announced result. Shows what the Satzung rule says.
struct ResolutionEditor: View {
    enum Result {
        case save(Resolution)
        case delete(UUID)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var r: Resolution
    let isDraft: Bool
    let meeting: Meeting
    let onDone: (Result) -> Void
    @State private var isNew: Bool

    init(resolution: Resolution, isDraft: Bool, meeting: Meeting, onDone: @escaping (Result) -> Void) {
        _r = State(initialValue: resolution)
        self.isDraft = isDraft
        self.meeting = meeting
        self.onDone = onDone
        let exists = meeting.agenda.contains { $0.resolutions.contains { $0.id == resolution.id } }
        _isNew = State(initialValue: !isDraft && !exists)
    }

    var body: some View {
        let evaluation = VoteEvaluator.evaluate(r, in: meeting)
        NavigationStack {
            Form {
                if !r.evidence.isEmpty {
                    Section("In der Aufnahme gehört") {
                        Text("„\(r.evidence)“")
                            .font(.callout.italic())
                            .foregroundStyle(Palette.muted)
                    }
                }

                Section {
                    Picker("Art", selection: $r.kind) {
                        ForEach(ResolutionKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField(r.kind == .wahl ? "z. B. Wahl der Kassenwartin" : "Antrag, so wie abgestimmt wurde",
                              text: $r.antragstext, axis: .vertical)
                        .font(Typo.document)
                        .lineLimit(2...8)
                } header: {
                    Text(r.kind == .wahl ? "Wahl" : "Antrag")
                } footer: {
                    switch r.kind {
                    case .satzungsaenderung, .zweckaenderung, .aufloesung:
                        Text("Den Antrag wörtlich eintragen. Erforderlich: \(meeting.rules.majority(for: r.kind).description).")
                    case .entlastung:
                        Text("Vorstandsmitglieder dürfen bei ihrer eigenen Entlastung nicht mitstimmen (§ 34 BGB). Ihre Stimmen gehören nicht in die Zählung.")
                    case .einfach, .wahl:
                        EmptyView()
                    }
                }

                if r.kind == .wahl {
                    Section("Gewählte Person") {
                        TextField("Name", text: $r.kandidat)
                            .textInputAutocapitalization(.words)
                        Picker("Nimmt die Wahl an", selection: $r.wahlAngenommen) {
                            Text("Nicht festgehalten").tag(Bool?.none)
                            Text("Ja").tag(Bool?.some(true))
                            Text("Nein").tag(Bool?.some(false))
                        }
                    }
                }

                Section {
                    Picker("Abstimmung", selection: $r.votes.mode) {
                        Text("Gezählt").tag(VoteMode.gezaehlt)
                        Text("Alle dafür").tag(VoteMode.einstimmig)
                        Text("Alle dagegen").tag(VoteMode.einstimmigAbgelehnt)
                        Text("Offen").tag(VoteMode.offen)
                    }
                    .pickerStyle(.segmented)
                    switch r.votes.mode {
                    case .gezaehlt:
                        CountRow(title: "Ja", value: $r.votes.yes)
                        CountRow(title: "Nein", value: $r.votes.no)
                        CountRow(title: "Enthaltungen", value: $r.votes.abstain)
                    case .einstimmig, .einstimmigAbgelehnt:
                        CountRow(title: "Enthaltungen", value: $r.votes.abstain)
                    case .offen:
                        Text("Noch kein Ergebnis eingetragen.")
                            .foregroundStyle(Palette.muted)
                    }
                } header: {
                    Text("Stimmen")
                } footer: {
                    if let present = meeting.anwesend {
                        Text("Anwesend: \(present) Stimmberechtigte.")
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(decisionText(evaluation.decision))
                            .font(.headline)
                            .foregroundStyle(evaluation.decision == .abgelehnt ? Palette.warning : Palette.ink)
                        Text(evaluation.reason)
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                        Text(sentence(evaluation.requirement))
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                    ForEach(evaluation.issues, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Palette.warning)
                    }
                    Picker("Verkündet", selection: $r.result) {
                        Text("Wie berechnet").tag(ResolutionOutcome?.none)
                        Text(r.kind == .wahl ? "Gewählt" : "Angenommen").tag(ResolutionOutcome?.some(.angenommen))
                        Text(r.kind == .wahl ? "Nicht gewählt" : "Abgelehnt").tag(ResolutionOutcome?.some(.abgelehnt))
                    }
                } header: {
                    Text("Ergebnis nach der Satzungsregel")
                } footer: {
                    Text("Enthaltungen zählen nicht mit, außer Ihre Satzung bestimmt etwas anderes (§ 32 BGB). Weicht das verkündete Ergebnis ab, steht ein Prüfhinweis vor dem Unterschreiben.")
                }

                if !isNew {
                    Section {
                        Button(isDraft ? "Vorschlag verwerfen" : "Beschluss löschen", role: .destructive) {
                            onDone(.delete(r.id))
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isDraft ? "Beschluss prüfen" : (isNew ? "Neuer Beschluss" : "Beschluss"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isDraft ? "Übernehmen" : "Sichern") {
                        var out = r
                        if out.votes.mode == .gezaehlt && out.votes.abstain == nil { out.votes.abstain = 0 }
                        if out.votes.mode == .einstimmig { out.votes.no = 0 }
                        if out.votes.mode == .einstimmigAbgelehnt { out.votes.yes = 0 }
                        onDone(.save(out))
                        dismiss()
                    }
                }
            }
        }
    }

    /// "erforderlich: …" → "Erforderlich: …."
    private func sentence(_ s: String) -> String {
        guard let first = s.first else { return s }
        return String(first).uppercased() + String(s.dropFirst()) + "."
    }

    private func decisionText(_ d: VoteDecision) -> String {
        switch d {
        case .angenommen: return r.kind == .wahl ? "Gewählt" : "Angenommen"
        case .abgelehnt: return r.kind == .wahl ? "Nicht gewählt" : "Abgelehnt"
        case .unklar: return "Noch nicht zu entscheiden"
        }
    }
}

/// A vote count: a number field plus a stepper for small corrections.
struct CountRow: View {
    let title: String
    @Binding var value: Int?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("–", value: $value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: 70)
            Stepper(title, value: Binding(get: { value ?? 0 }, set: { value = max(0, $0) }), in: 0...5000)
                .labelsHidden()
        }
    }
}
