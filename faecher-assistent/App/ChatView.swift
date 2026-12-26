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
        VStack(spacing: 4) {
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
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || store.isAsking)
                .accessibilityLabel("Senden")
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: 680)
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

    /// Texts and rules in the core (`AnswerMode`, tested): Apple Intelligence by default where it runs, otherwise
    /// the search with the reason. Devices that can never run the model get no switch.
    private var text: String { store.answerMode.notice(notesCount: notesCount) }
    private var offersSettings: Bool { store.answerMode.offersSettings }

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
                if let quotes = message.quotes, quotes.count == message.sources.count {
                    // The student's own lines, to compare with what the model made of them.
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(zip(message.sources, quotes).enumerated()), id: \.offset) { _, pair in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pair.0).font(.caption.weight(.semibold))
                                Text(pair.1.components(separatedBy: "\n").map { "„\($0)“" }.joined(separator: "\n"))
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.rule).frame(width: 2) }
                } else if !message.sources.isEmpty {
                    Label(message.sources.joined(separator: message.origin == .model ? "\n" : ", "), systemImage: "note.text")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                if message.origin == .model {
                    Text("Apple Intelligence (Beta), aus deinen Notizen. Kann etwas verdrehen: Vergleich mit den Zeilen oben.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                } else if message.origin == .notesAfterModel {
                    Text("Apple Intelligence hatte keine Antwort mit Beleg. Das hier hat die Suche gefunden.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                } else if message.origin == .notesAfterModelError {
                    Text("Apple Intelligence konnte gerade nicht antworten. Das hier hat die Suche gefunden.")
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

/// "Apple Intelligence nutzen (Beta)": on by default where the device can run it; the student can switch it off.
struct AnswerSettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let availability = AppleModel.availability
        NavigationStack {
            Form {
                Section {
                    Toggle("Apple Intelligence nutzen (Beta)", isOn: Binding(
                        get: { store.data.answersWithAppleModel && !availability.isPermanent },
                        set: { store.setAnswersWithAppleModel($0) }))
                        .disabled(availability.isPermanent)
                } footer: {
                    Text("Apple Intelligence schreibt die Antwort aus deinen Notizen, direkt auf deinem Gerät. Deine Notizen gehen dabei nicht ins Internet. Jede Antwort nennt die Stellen, aus denen sie stammt. Findet sich kein Beleg, antwortet die Suche. Fragen nach Terminen beantwortet immer die App selbst.")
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
