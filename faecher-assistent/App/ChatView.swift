import SwiftUI
import FaecherCore

struct ChatView: View {
    @Environment(Store.self) private var store
    let subject: Subject
    @State private var draft = ""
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
                        PreviewNotice(notesCount: store.notes(for: subject.id).count)
                        ForEach(messages) { m in
                            MessageView(message: m, tint: Palette.color(subject)).id(m.id)
                        }
                        if store.isAsking {
                            ProgressView().padding(.leading, 4)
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
        let q = text
        draft = ""
        Task { await store.ask(q, subject: subject) }
    }
}

/// Honest label while the real model is not switched on.
private struct PreviewNotice: View {
    let notesCount: Int

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(Palette.muted)
            Text(notesCount == 0
                 ? "Vorschau: Antworten kommen bisher nur aus deinen Notizen und Terminen. Noch keine Notizen in diesem Fach."
                 : "Vorschau: Antworten kommen bisher nur aus deinen \(notesCount) Notizen und Terminen, ohne KI.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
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
                    Label(message.sources.joined(separator: ", "), systemImage: "note.text")
                        .font(.caption)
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
