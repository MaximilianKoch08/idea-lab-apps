import SwiftUI
import VereinsprotokollCore

/// One TOP after the meeting: the text for the protocol, recognised resolutions to confirm, the transcript.
struct ReviewView: View {
    @Environment(Store.self) private var store
    let meetingID: UUID
    let itemID: UUID
    @Binding var path: [Route]

    @State private var editing: EditTarget?
    @State private var showTranscript = false
    @State private var player = Player()
    @State private var regenerating = false

    struct EditTarget: Identifiable {
        let resolution: Resolution
        let isDraft: Bool
        var id: UUID { resolution.id }
    }

    var body: some View {
        if let m = store.meeting(meetingID), let item = m.item(itemID) {
            content(m, item)
        } else {
            Text("Dieser TOP ist nicht mehr in der Tagesordnung.")
                .foregroundStyle(Palette.muted)
        }
    }

    private func content(_ m: Meeting, _ item: AgendaItem) -> some View {
        let index = m.agenda.firstIndex { $0.id == item.id } ?? 0
        let next = m.agenda.indices.contains(index + 1) ? m.agenda[index + 1] : nil
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(text: "TOP \(item.number) von \(m.agenda.count)")
                    Text(item.title)
                        .font(Typo.documentTitle)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }

            notesSection(m, item)

            if !item.drafts.isEmpty {
                Section {
                    ForEach(item.drafts) { draft in draftRow(draft, in: m) }
                } header: {
                    Text("Aus der Aufnahme erkannt")
                } footer: {
                    Text("Erst nach Ihrer Bestätigung steht ein Beschluss im Protokoll.")
                }
            }

            Section {
                ForEach(item.resolutions) { r in
                    Button {
                        editing = EditTarget(resolution: r, isDraft: false)
                    } label: {
                        resolutionSummary(r, in: m)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    editing = EditTarget(resolution: Resolution(), isDraft: false)
                } label: {
                    Label("Beschluss hinzufügen", systemImage: "plus")
                }
            } header: {
                Text("Beschlüsse")
            }

            if !item.transcriptExcerpt.isEmpty || (m.recording.map { !$0.audioDeleted } ?? false) {
                transcriptSection(m, item)
            }

            if let next {
                Section {
                    Button {
                        path.removeLast()
                        path.append(.review(meeting: m.id, item: next.id))
                    } label: {
                        Label("Weiter mit TOP \(next.number): \(next.title)", systemImage: "arrow.right")
                    }
                }
            } else {
                Section {
                    Button {
                        path.removeLast()
                        path.append(.protocolPreview(m.id))
                    } label: {
                        Label("Zum Protokoll", systemImage: "doc.text")
                    }
                }
            }
        }
        .navigationTitle("TOP \(item.number)")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { target in
            ResolutionEditor(resolution: target.resolution, isDraft: target.isDraft, meeting: m) { result in
                store.edit(m.id) { meeting in
                    switch result {
                    case .save(let r):
                        if target.isDraft {
                            MeetingAnalysis.confirmDraft(r, itemID: item.id, in: &meeting)
                        } else if let i = meeting.agenda.firstIndex(where: { $0.id == item.id }) {
                            if let j = meeting.agenda[i].resolutions.firstIndex(where: { $0.id == r.id }) {
                                meeting.agenda[i].resolutions[j] = r
                            } else {
                                meeting.agenda[i].resolutions.append(r)
                            }
                        }
                    case .delete(let id):
                        if target.isDraft {
                            MeetingAnalysis.discardDraft(id, itemID: item.id, in: &meeting)
                        } else if let i = meeting.agenda.firstIndex(where: { $0.id == item.id }) {
                            meeting.agenda[i].resolutions.removeAll { $0.id == id }
                        }
                    }
                }
            }
        }
        .onDisappear { player.stop() }
    }

    // MARK: Notes

    private func notesSection(_ m: Meeting, _ item: AgendaItem) -> some View {
        Section {
            TextEditor(text: Binding(
                get: { store.meeting(m.id)?.item(item.id)?.notes ?? "" },
                set: { text in
                    store.edit(m.id) { meeting in
                        guard let i = meeting.agenda.firstIndex(where: { $0.id == item.id }) else { return }
                        meeting.agenda[i].notes = text
                        // Whoever edits the draft has read it.
                        meeting.agenda[i].summarySource = .manuell
                    }
                }))
                .font(Typo.document)
                .frame(minHeight: 150)
            if item.summarySource == .auszug || item.summarySource == .geraetemodell {
                Button {
                    store.edit(m.id) { meeting in
                        guard let i = meeting.agenda.firstIndex(where: { $0.id == item.id }) else { return }
                        meeting.agenda[i].summarySource = .manuell
                    }
                } label: {
                    Label("Gelesen und so übernehmen", systemImage: "checkmark")
                }
            }
            if !item.transcriptExcerpt.isEmpty {
                Button {
                    regenerate(m, item)
                } label: {
                    Label(regenerating ? "Entwurf wird geschrieben …" : "Neuen Entwurf aus der Abschrift",
                          systemImage: "arrow.counterclockwise")
                }
                .disabled(regenerating)
            }
        } header: {
            Text("Text im Protokoll")
        } footer: {
            if let source = item.summarySource, source != .manuell {
                Text("\(source.label). Bitte lesen und korrigieren: Namen und Zahlen werden beim Hören leicht falsch verstanden.")
            } else if item.transcriptExcerpt.isEmpty {
                Text("Was wurde besprochen? Sachlich, in ganzen Sätzen, ohne wörtliche Rede.")
            }
        }
    }

    private func regenerate(_ m: Meeting, _ item: AgendaItem) {
        regenerating = true
        Task {
            let result = await Summarizer.summarize(title: item.title, transcript: item.transcriptExcerpt)
            store.edit(m.id) { meeting in
                guard let i = meeting.agenda.firstIndex(where: { $0.id == item.id }) else { return }
                meeting.agenda[i].notes = result.text
                meeting.agenda[i].summarySource = result.source
            }
            regenerating = false
        }
    }

    // MARK: Resolutions

    private func draftRow(_ draft: Resolution, in m: Meeting) -> some View {
        let proposalNotes = notes(for: draft)
        return VStack(alignment: .leading, spacing: 8) {
            if !draft.evidence.isEmpty {
                Text("„\(draft.evidence)“")
                    .font(.callout.italic())
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            resolutionSummary(draft, in: m)
            ForEach(proposalNotes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(Palette.warning)
            }
            HStack(spacing: 10) {
                Button {
                    editing = EditTarget(resolution: draft, isDraft: true)
                } label: {
                    Text("Prüfen und übernehmen")
                }
                .buttonStyle(.borderedProminent)
                Button("Verwerfen", role: .destructive) {
                    store.edit(m.id) { MeetingAnalysis.discardDraft(draft.id, itemID: itemID, in: &$0) }
                }
                .buttonStyle(.bordered)
            }
            .font(.subheadline)
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    /// What a draft is missing, said plainly.
    private func notes(for draft: Resolution) -> [String] {
        var out: [String] = []
        if draft.antragstext.isEmpty { out.append("Antragstext nicht erkannt, bitte eintragen.") }
        if draft.result == nil { out.append("Das Ergebnis wurde nicht ausdrücklich verkündet.") }
        if draft.votes.mode == .gezaehlt && !draft.votes.isComplete { out.append("Stimmen unvollständig.") }
        if draft.kind == .wahl && draft.wahlAngenommen == nil { out.append("Annahme der Wahl nicht gehört.") }
        return out
    }

    private func resolutionSummary(_ r: Resolution, in m: Meeting) -> some View {
        let block = MinutesRenderer.resolution(r, in: m)
        return VStack(alignment: .leading, spacing: 3) {
            Text(r.kind.title.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(Palette.muted)
            Text(block.antrag)
                .font(Typo.document)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(block.voteLine)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(block.isRejected ? Palette.warning : Palette.ink)
            ForEach(block.extraLines, id: \.self) { line in
                Text(line).font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Transcript

    private func transcriptSection(_ m: Meeting, _ item: AgendaItem) -> some View {
        Section {
            if let rec = m.recording, !rec.audioDeleted, let span = TranscriptAssigner.spans(markers: rec.markers, agenda: m.agenda,
                                                                           duration: rec.duration)[item.id] {
                Button {
                    if player.isPlaying {
                        player.stop()
                    } else {
                        player.play(url: Store.recordingURL(rec.fileName), from: span.lowerBound, until: span.upperBound)
                    }
                } label: {
                    Label(player.isPlaying ? "Anhören beenden (\(GermanFormat.elapsed(player.position)))"
                                           : "Diesen TOP anhören (ab \(GermanFormat.elapsed(span.lowerBound)))",
                          systemImage: player.isPlaying ? "stop.fill" : "play.fill")
                }
            }
            if !item.transcriptExcerpt.isEmpty {
                DisclosureGroup(isExpanded: $showTranscript) {
                    Text(item.transcriptExcerpt)
                        .font(.callout)
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 4)
                } label: {
                    Text("Abschrift (\(item.transcriptExcerpt.split(separator: " ").count) Wörter)")
                }
            }
        } header: {
            Text("Aufnahme")
        }
    }
}
