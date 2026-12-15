import SwiftUI
import VereinsprotokollCore

/// One meeting from preparation to signed protocol: details, agenda, recording, transcript, TOPs, protocol.
struct MeetingView: View {
    @Environment(Store.self) private var store
    @Environment(Transcriber.self) private var transcriber
    let meetingID: UUID
    @Binding var path: [Route]

    @State private var showDetails = false
    @State private var showAgenda = false
    @State private var confirmNewRecording = false

    var body: some View {
        if let m = store.meeting(meetingID) {
            content(m)
        } else {
            Text("Diese Versammlung gibt es nicht mehr.")
                .foregroundStyle(Palette.muted)
        }
    }

    private func content(_ m: Meeting) -> some View {
        let hints = Pruefung.hinweise(m)
        let missing = hints.filter { $0.schwere == .fehlt }.count
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.vereinName.isEmpty ? "Verein ohne Namen" : m.vereinName)
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                    Text(m.kind.title)
                        .font(Typo.documentTitle)
                        .foregroundStyle(Palette.ink)
                    Text(GermanFormat.longDate(m.date) + (m.beginn.map { ", \($0.text)" } ?? ""))
                        .font(.subheadline)
                        .foregroundStyle(Palette.ink)
                    if !m.ort.isEmpty {
                        Text(m.ort).font(.subheadline).foregroundStyle(Palette.muted)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            }

            Section("Vorbereitung") {
                Button { showDetails = true } label: {
                    row(title: "Angaben zur Versammlung", detail: detailsSummary(m), symbol: "list.bullet.rectangle")
                }
                Button { showAgenda = true } label: {
                    row(title: "Tagesordnung", detail: m.agenda.isEmpty ? "Noch keine TOPs" : "\(m.agenda.count) TOPs",
                        symbol: "list.number")
                }
            }

            recordingSection(m)

            if !m.agenda.isEmpty {
                Section {
                    ForEach(m.agenda) { item in
                        Button { path.append(.review(meeting: m.id, item: item.id)) } label: { topRow(item) }
                    }
                } header: {
                    Text("Verlauf und Beschlüsse")
                } footer: {
                    if m.transcriptionState != .fertig {
                        Text("Tippen Sie auf einen TOP, um zu notieren, was besprochen und beschlossen wurde.")
                    }
                }
            }

            Section {
                Button { path.append(.protocolPreview(m.id)) } label: {
                    row(title: "Protokoll ansehen und teilen",
                        detail: missing == 0 ? "Bereit zum Unterschreiben"
                            : (missing == 1 ? "1 Angabe fehlt noch" : "\(missing) Angaben fehlen noch"),
                        symbol: "doc.text")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(m.kind.isBoardMeeting ? "Sitzung" : "Versammlung")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showDetails) { MeetingEditorView(meeting: m) }
        .sheet(isPresented: $showAgenda) { AgendaEditorView(meeting: m) }
    }

    // MARK: Recording and transcript

    @ViewBuilder
    private func recordingSection(_ m: Meeting) -> some View {
        Section {
            if let rec = m.recording {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Aufnahme vom \(GermanFormat.shortDate(rec.startedAt))")
                        .foregroundStyle(Palette.ink)
                    Text(recordingDetail(rec))
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
                transcriptRows(m)
                Button("Neu aufnehmen …") { confirmNewRecording = true }
                    .foregroundStyle(Palette.muted)
                    .confirmationDialog("Die bisherige Aufnahme wird ersetzt.", isPresented: $confirmNewRecording,
                                        titleVisibility: .visible) {
                        Button("Neu aufnehmen", role: .destructive) { path.append(.recording(m.id)) }
                    } message: {
                        Text("Abschrift und erkannte Beschlüsse bleiben, bis Sie eine neue Abschrift erstellen.")
                    }
            } else {
                Button {
                    path.append(.recording(m.id))
                } label: {
                    Label("Aufnahme starten", systemImage: "mic")
                        .font(.headline)
                }
                .disabled(m.agenda.isEmpty)
            }
        } header: {
            Text("Aufnahme")
        } footer: {
            if m.recording == nil {
                Text(m.agenda.isEmpty
                     ? "Legen Sie zuerst die Tagesordnung an. Während der Aufnahme tippen Sie bei jedem neuen Punkt auf „Nächster TOP“."
                     : "Während der Aufnahme tippen Sie bei jedem neuen Punkt auf „Nächster TOP“. So landet alles beim richtigen TOP.")
            }
        }
    }

    @ViewBuilder
    private func transcriptRows(_ m: Meeting) -> some View {
        if transcriber.meetingID == m.id, transcriber.isBusy {
            VStack(alignment: .leading, spacing: 6) {
                Text(transcriber.statusText)
                    .foregroundStyle(Palette.ink)
                ProgressView(value: transcriber.progress)
                Text("Das dauert etwa ein Viertel der Aufnahmelänge. Lassen Sie die App dabei geöffnet.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                Button("Abbrechen", role: .cancel) { transcriber.cancel() }
                    .font(.footnote)
            }
            .padding(.vertical, 4)
        } else if transcriber.meetingID == m.id, let problem = transcriber.problem {
            Text(problem)
                .font(.footnote)
                .foregroundStyle(Palette.warning)
            startTranscriptionButton(m, label: "Noch einmal versuchen")
        } else {
            switch m.transcriptionState {
            case .keine:
                startTranscriptionButton(m, label: "Abschrift erstellen")
            case .fertig:
                Label("Abschrift fertig, auf die TOPs verteilt", systemImage: "checkmark")
                    .foregroundStyle(Palette.ink)
                startTranscriptionButton(m, label: "Abschrift neu erstellen")
                    .foregroundStyle(Palette.muted)
            case .nichtVerfuegbar:
                Text(Transcriber.unavailableText)
                    .font(.footnote)
                    .foregroundStyle(Palette.ink)
            }
        }
    }

    private func startTranscriptionButton(_ m: Meeting, label: String) -> some View {
        Button {
            transcriber.start(meetingID: m.id, store: store)
        } label: {
            Label(label, systemImage: "text.quote")
        }
        .disabled(transcriber.isBusy)
    }

    private func recordingDetail(_ rec: RecordingInfo) -> String {
        var parts: [String] = []
        if let d = rec.duration { parts.append(GermanFormat.duration(d)) } else { parts.append("unterbrochen, Länge unbekannt") }
        let changes = max(0, rec.markers.count - 1)
        parts.append(changes == 1 ? "1 TOP-Wechsel" : "\(changes) TOP-Wechsel")
        return parts.joined(separator: " · ")
    }

    // MARK: Rows

    private func row(title: String, detail: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Palette.accent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Palette.ink)
                Text(detail).font(.footnote).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func topRow(_ item: AgendaItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(item.number)")
                .font(.body.monospacedDigit())
                .foregroundStyle(Palette.muted)
                .frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).foregroundStyle(Palette.ink)
                Text(topStatus(item)).font(.footnote).foregroundStyle(item.drafts.isEmpty ? Palette.muted : Palette.warning)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func topStatus(_ item: AgendaItem) -> String {
        if !item.drafts.isEmpty {
            return item.drafts.count == 1 ? "1 erkannter Beschluss wartet auf Bestätigung"
                : "\(item.drafts.count) erkannte Beschlüsse warten auf Bestätigung"
        }
        var parts: [String] = []
        if item.notes.isEmpty { parts.append("noch kein Text") }
        else if item.summarySource == .auszug || item.summarySource == .geraetemodell { parts.append("Entwurf, bitte lesen") }
        else { parts.append("Text fertig") }
        if !item.resolutions.isEmpty {
            parts.append(item.resolutions.count == 1 ? "1 Beschluss" : "\(item.resolutions.count) Beschlüsse")
        }
        return parts.joined(separator: " · ")
    }

    private func detailsSummary(_ m: Meeting) -> String {
        var parts: [String] = []
        if let a = m.anwesend {
            parts.append(m.mitgliederGesamt.map { "\(a) von \($0) anwesend" } ?? "\(a) anwesend")
        } else {
            parts.append("Anwesenheit fehlt")
        }
        parts.append(m.protokollfuehrung.isEmpty ? "Protokollführung fehlt" : "Protokoll: \(m.protokollfuehrung)")
        return parts.joined(separator: " · ")
    }
}
