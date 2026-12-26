import SwiftUI
import FaecherCore

struct ChatView: View {
    @Environment(Store.self) private var store
    let subject: Subject
    @State private var draft = ""
    @State private var showSettings = false
    @FocusState private var focused: Bool

    private var suggestions: [String] {
        let titles = store.notes(for: subject.id).prefix(2).map { "Was ist wichtig bei \($0.title)?" }
        return ["Wann ist die nächste Klausur?"] + titles
    }

    var body: some View {
        let messages = store.messages(for: subject.id)
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        PreviewNotice(notesCount: store.notes(for: subject.id).count, showSettings: $showSettings)
                        ForEach(messages) { m in
                            MessageView(message: m, tint: Palette.color(subject)).id(m.id)
                        }
                        if store.askingSubject == subject.id {
                            AnsweringRow(slow: store.usesAppleModel) { store.cancelAsking() }
                        }
                        if messages.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Zum Beispiel").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                                ForEach(suggestions, id: \.self) { s in
                                    Button(s) { send(s) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) {
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                .onAppear { if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            inputBar
        }
        .sheet(isPresented: $showSettings) { AnswerSettingsView() }
    }

    private var inputBar: some View {
        let left = store.tutorIsStandIn ? Int.max : store.questionsLeft
        return VStack(spacing: 4) {
            Divider().overlay(Palette.rule)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Frage zu \(subject.name)", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Palette.rule))
                    .submitLabel(.send)
                    .onSubmit { send(draft) }
                Button { send(draft) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || left == 0 || store.isAsking)
                .accessibilityLabel("Senden")
            }
            .padding(.horizontal, 12)
            if !store.tutorIsStandIn {
                Text(left == 0 ? "Heute keine Fragen mehr frei. Morgen geht's weiter." : "Noch \(left) Fragen heute")
                    .font(.caption2)
                    .foregroundStyle(left == 0 ? Palette.alert : Palette.muted)
            }
            Color.clear.frame(height: 6)
        }
        .background(Palette.paper)
    }

    private func send(_ text: String) {
        // Return pressed while an answer is still being written: keep the text instead of losing it.
        guard !store.isAsking, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let q = text
        draft = ""
        Task {
            // Cancelled: the question comes back into the field (unless something new was typed meanwhile).
            if !(await store.ask(q, subject: subject)), draft.isEmpty { draft = q }
        }
    }
}

/// While an answer is being written. The on-device model takes a few seconds, so it can be stopped.
private struct AnsweringRow: View {
    let slow: Bool
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            if slow {
                Text("Antwort wird geschrieben …").font(.footnote).foregroundStyle(Palette.muted)
                Button("Abbrechen", action: cancel).font(.footnote.weight(.semibold))
            }
        }
        .padding(.leading, 4)
    }
}

/// Honest label: where the answers come from in this chat.
private struct PreviewNotice: View {
    @Environment(Store.self) private var store
    let notesCount: Int
    @Binding var showSettings: Bool

    private var text: String {
        if store.usesAppleModel {
            return notesCount == 0
                ? "Beta: Apple Intelligence antwortet aus deinen Notizen, auf deinem Gerät. Noch keine Notizen in diesem Fach."
                : "Beta: Apple Intelligence antwortet aus deinen \(notesCount) Notizen, auf deinem Gerät. Prüf die genannten Stellen."
        }
        if store.data.answersWithAppleModel {
            return AppleModel.availability.explanation
        }
        return notesCount == 0
            ? "Vorschau: Antworten kommen bisher nur aus deinen Notizen und Terminen. Noch keine Notizen in diesem Fach."
            : "Vorschau: Antworten kommen bisher nur aus deinen \(notesCount) Notizen und Terminen, ohne KI."
    }

    /// Phones that can never run the model see the notice exactly as before, without the switch.
    private var offersSettings: Bool {
        store.data.answersWithAppleModel || !AppleModel.availability.isPermanent
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: store.usesAppleModel ? "sparkles" : "doc.text.magnifyingglass").foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if offersSettings {
                    Button("Antworten einstellen") { showSettings = true }
                        .font(.footnote.weight(.semibold))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.rule, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

private struct MessageView: View {
    let message: ChatMessage
    let tint: Color

    var body: some View {
        if message.role == .student {
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(message.text)
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !message.sources.isEmpty {
                    Label(message.sources.joined(separator: message.origin == .model ? "\n" : ", "), systemImage: "note.text")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                if message.origin == .model {
                    Text("Apple Intelligence (Beta), nur aus deinen Notizen. Kann trotzdem Fehler enthalten.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                } else if message.origin == .notesAfterModel {
                    Text("Apple Intelligence hatte keine Antwort mit Beleg. Das hier hat die Suche gefunden.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.trailing, 24)
        }
    }
}

/// "Antworten mit Apple Intelligence (Beta)": off by default; nothing changes until the student switches it on.
struct AnswerSettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let availability = AppleModel.availability
        NavigationStack {
            Form {
                Section {
                    Toggle("Antworten mit Apple Intelligence (Beta)", isOn: Binding(
                        get: { store.data.answersWithAppleModel },
                        set: { store.setAnswersWithAppleModel($0) }))
                        .disabled(availability.isPermanent && !store.data.answersWithAppleModel)
                } footer: {
                    Text("Apple Intelligence schreibt die Antwort aus deinen Notizen, direkt auf deinem Gerät und kostenlos. Jede Antwort nennt die Stellen, aus denen sie stammt. Findet sich kein Beleg, antwortet wie bisher die Suche. Fragen nach Terminen beantwortet immer die App selbst.")
                }
                Section("Status") {
                    Text(availability.explanation)
                        .font(.subheadline)
                        .foregroundStyle(availability == .available ? Palette.ink : Palette.muted)
                }
            }
            .navigationTitle("Antworten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }
}
