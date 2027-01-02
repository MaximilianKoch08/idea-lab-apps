import SwiftUI
import FaecherCore

extension Store {
    /// The note an answer was put into, while it is still there.
    func keptNote(_ m: ChatMessage) -> Note? { m.keptIn.flatMap(note) }

    /// Puts an answer into a new note of the subject, or below what stands in `target`.
    func keep(_ m: ChatMessage, in target: UUID?, subject: UUID) {
        guard !isReadOnly, let at = data.messages.firstIndex(where: { $0.id == m.id }), data.subject(subject) != nil else { return }
        let question = AnswerNote.question(for: m, in: data.messages), locked = AnswerNote.isFromLocked(m, notes: data.notes)
        /// The subject of a source, where it is another one.
        let others = (m.refs ?? []).map { ref in note(ref.note).flatMap { $0.subjectID == subject ? nil : data.subject($0.subjectID)?.name } ?? "" }
        let id: UUID
        if let target {
            // What was typed there a moment ago first.
            editors[target]?()
            guard let i = data.notes.firstIndex(where: { $0.id == target }), !locked else { return }
            AnswerNote.append(m, question: question, subjects: others, to: &data.notes[i], calendar: schedule.calendar)
            data.notes[i].editedAt = now
            outsideEdits[target, default: 0] += 1
            id = target
        } else {
            let n = AnswerNote.note(m, question: question, subject: subject, subjects: others, isLocked: locked, now: now, calendar: schedule.calendar)
            data.notes.append(n)
            id = n.id
        }
        data.messages[at].keptIn = id
        save()
    }
}

/// Where an answer goes: a new note, or one that is there.
struct KeepAnswerView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let message: ChatMessage
    /// Chosen in the chat over all subjects, where nobody can know it.
    @State private var subject: UUID?

    private var locked: Bool { AnswerNote.isFromLocked(message, notes: store.data.notes) }
    private var place: UUID? {
        if message.subjectID != Subject.everything.id { return message.subjectID }
        return subject ?? message.refs?.lazy.compactMap { store.note($0.note)?.subjectID }.first ?? store.data.subjects.first?.id
    }

    var body: some View {
        let notes = place.map { store.notes(for: $0).filter(AnswerNote.canTake) } ?? []
        NavigationStack {
            Form {
                if message.subjectID == Subject.everything.id {
                    Section {
                        Picker("Fach", selection: Binding(get: { place }, set: { subject = $0 })) {
                            ForEach(store.data.subjects) { s in Text(s.name).tag(UUID?.some(s.id)) }
                        }
                    }
                }
                Section {
                    row("Neue Notiz", AnswerNote.title(AnswerNote.question(for: message, in: store.data.messages)), "square.and.pencil") { keep(in: nil) }
                } footer: {
                    Text(locked ? "Die Antwort stammt aus einer Datei, die für den Assistenten gesperrt ist. Die Notiz ist es dann auch."
                         : "Die Quellen kommen mit, und dass es vom Assistenten ist.")
                }
                if !locked, !notes.isEmpty {
                    Section("Unten anfügen an") {
                        ForEach(notes) { n in row(n.title.isEmpty ? "Ohne Titel" : n.title, nil, n.symbol) { keep(in: n.id) } }
                    }
                }
            }
            .paperForm()
            .navigationTitle("In eine Notiz")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, _ detail: String?, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Palette.muted).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Palette.ink)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Palette.muted).lineLimit(2) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func keep(in note: UUID?) {
        guard let place else { return }
        store.keep(message, in: note, subject: place)
        dismiss()
    }
}
