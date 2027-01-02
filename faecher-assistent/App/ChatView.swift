import SwiftUI
import FaecherCore

/// The assistant of one subject, or with `Subject.everything` the one over all of them. Older conversations stay in
/// "Verlauf".
struct ChatView: View {
    @Environment(Store.self) private var store
    let subject: Subject
    /// Asked already on the way here, in the field of the start page.
    var first: String?
    /// Beside this open file: the answer comes from it, and from others where it does not help.
    var file: UUID?
    /// In the column beside a file, which has a bar of its own.
    var isPanel = false
    var closePanel: () -> Void = {}
    @State private var draft = ""
    @State private var hasAskedFirst = false
    @State private var showSettings = UserDefaults.standard.string(forKey: "screenshotScene") == "kieinstellungen"
    @State private var isGone = false
    /// This answer goes into a note.
    @State private var keeping: ChatMessage?
    @FocusState private var focused: Bool
    @Environment(\.desk) private var desk
    /// Asked about one file only, in the chat over everything about one subject. nil: all files.
    @State private var scope: UUID?
    /// How far it may look beside an open file. Kept: who wants only the file wants it the next time too.
    @AppStorage("assistentReichweite") private var reach = Store.Reach.subject
    /// The launch argument is only set for screenshots.
    @State private var showHistory = UserDefaults.standard.string(forKey: "screenshotScene") == "verlauf"

    private var readable: [Note] { store.notes(for: subject.id).filter(\.isReadByAssistant) }
    /// What a question can be narrowed down to: name and symbol.
    private var scopes: [(id: UUID, name: String, symbol: String)] {
        if subject.isEverything {
            let used = Set(readable.map(\.subjectID))
            return store.data.subjects.filter { used.contains($0.id) }.map { ($0.id, $0.name, "books.vertical") }
        }
        return readable.map { ($0.id, $0.title.isEmpty ? "Ohne Titel" : $0.title, $0.symbol) }
    }
    private var allScopes: String { subject.isEverything ? "Alle Fächer" : "Alle \(readable.count) Dateien" }
    private var tint: Color { subject.isEverything ? Palette.accent : Palette.color(subject) }

    private var openFile: Note? { file.flatMap(store.note) }
    private var page: Int? { openFile.flatMap { n in (n.notebook?.pages.count ?? 1) > 1 ? store.shownPages[n.id] : nil } }

    private var suggestions: [String] {
        if let openFile {
            let here = openFile.isNotebook ? "diese Seite" : openFile.source == .file ? "diese Datei" : "diese Notiz"
            guard store.usesModel else { return ["Worum geht es hier?", "Wann ist die nächste Klausur?"] }
            return ["Fass \(here) kurz zusammen", "Erklär mir \(here) Schritt für Schritt"] + (store.strongModel == nil ? [] : ["Stell mir drei Fragen zu \(here == "diese Seite" ? "dieser Seite" : here == "diese Datei" ? "dieser Datei" : "dieser Notiz")"])
        }
        let titles = readable.filter { !$0.title.isEmpty }.prefix(2).map { "Was ist wichtig bei \($0.title)?" }
        return [subject.isEverything ? "Was steht als Nächstes an?" : "Wann ist die nächste Klausur?"] + titles
    }

    var body: some View {
        let messages = store.messages(for: subject.id, file: file), chat = store.currentChat(for: subject.id, file: file)
        let hasHistory = !store.conversations(for: subject.id).isEmpty
        VStack(spacing: 0) {
            if !isPanel, !subject.isEverything, hasHistory { chatBar(isNew: messages.isEmpty) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if file != nil, messages.isEmpty { aboutThisFile }
                        PreviewNotice(notesCount: readable.count, switchedOff: store.notes(for: subject.id).count - readable.count,
                                      everything: subject.isEverything, showSettings: $showSettings)
                        ForEach(messages) { m in
                            MessageView(message: m, tint: tint, subjects: subject.isEverything || file != nil && reach == .everything ? subjects(of: m) : [], kept: store.keptNote(m),
                                        keep: AnswerNote.isWorthKeeping(m) && !store.isReadOnly && !store.data.subjects.isEmpty ? { focused = false; keeping = m } : nil, openKept: openKept) { open(m, $0) }.id(m.id)
                        }
                        if store.askingChat == chat {
                            AnsweringRow(slow: store.usesModel, step: store.answerStep) { store.cancelAsking() }.id("antwort")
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
                    if let last = messages.last { follow(last.id, proxy) }
                }
                .onChange(of: store.askingChat) {
                    if store.askingChat == chat { follow("antwort", proxy) }
                }
                .onAppear { if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            inputBar
        }
        .sheet(isPresented: $showSettings) { AnswerSettingsView() }
        .sheet(item: $keeping) { KeepAnswerView(message: $0) }
        .sheet(isPresented: $showHistory) { HistoryView(subject: subject, file: file) }
        .onAppear {
            // The launch argument is only set for screenshots.
            if UserDefaults.standard.string(forKey: "screenshotScene") == "merken" {
                Task { try? await Task.sleep(for: .seconds(1)); keeping = store.messages(for: subject.id).last }
            }
            guard let first, !hasAskedFirst else { return }
            hasAskedFirst = true
            send(first)
        }
        .toolbar {
            if subject.isEverything, !isPanel {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }.accessibilityLabel("Verlauf").disabled(!hasHistory)
                    Button { store.newChat(for: subject.id); focused = true } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("Neuer Chat").disabled(messages.isEmpty)
                }
            }
            if isPanel {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }.accessibilityLabel("Verlauf").disabled(!hasHistory)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { store.newChat(for: subject.id, file: file); focused = true } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("Neuer Chat").disabled(messages.isEmpty)
                    Button(action: closePanel) { Image(systemName: "xmark") }.accessibilityLabel("Assistent schließen")
                }
            }
        }
        .alert("Diese Datei gibt es nicht mehr", isPresented: $isGone) { Button("OK", role: .cancel) {} } message: {
            Text("Vielleicht liegt sie noch unter „Dateien“ in „Zuletzt gelöscht“.")
        }
    }

    /// A new row has its place only a moment later; a long answer needs a second look.
    private func follow(_ id: some Hashable & Sendable, _ proxy: ScrollViewProxy) {
        Task { @MainActor in
            for wait in [60, 350] {
                try? await Task.sleep(for: .milliseconds(wait))
                withAnimation { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private func chatBar(isNew: Bool) -> some View {
        HStack {
            Button { showHistory = true } label: { Label("Verlauf", systemImage: "clock.arrow.circlepath").touchHeight() }
            Spacer()
            Button { store.newChat(for: subject.id); focused = true } label: { Label("Neuer Chat", systemImage: "square.and.pencil").touchHeight() }
                .disabled(isNew)
        }
        .font(.subheadline)
        .padding(.horizontal, 18)
        .frame(maxWidth: 680)
    }

    /// Whose file each source is.
    private func subjects(of m: ChatMessage) -> [String] {
        (m.refs ?? []).map { ref in store.data.subject(store.note(ref.note)?.subjectID)?.name ?? "" }
    }

    private var inputBar: some View {
        VStack(spacing: 4) {
            Divider().overlay(Palette.rule)
            if store.isAsking, store.askingChat != store.currentChat(for: subject.id, file: file) {
                Text("In einem anderen Chat wird noch geantwortet. Danach kannst du hier fragen.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 24).padding(.top, 6)
                    .frame(maxWidth: 680, alignment: .leading)
            }
            if file != nil { contextBar } else if scopes.count > 1 { scopeMenu }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(file == nil ? "Frage zu \(picked?.name ?? subject.name)" : "Frage zu dieser Datei", text: $draft, axis: .vertical)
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

    // MARK: Beside an open file

    /// What it has in front of it, said once before the first question.
    private var aboutThisFile: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let openFile, !openFile.isReadByAssistant {
                Text("Diese Datei ist für den Assistenten gesperrt. Er antwortet nur aus den anderen.").foregroundStyle(Palette.ink)
                Button("Für den Assistenten freigeben") { store.setReadByAssistant(openFile.id, true) }.font(.footnote.weight(.semibold)).disabled(store.isReadOnly)
            } else {
                Text(openFile == nil ? "Schreib erst etwas in die neue Datei, dann hat sie der Assistent vor sich." : "Ich habe „\(name(of: openFile))“ vor mir\(page.map { ", gerade Seite \($0)" } ?? "").")
                    .foregroundStyle(Palette.ink)
                Text(reach == .file ? "Ich antworte nur daraus." : "Steht die Antwort dort nicht, sehe ich in \(reach == .everything ? "allen anderen Dateien" : "deinen anderen Dateien zu \(subject.name)") nach.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func name(of n: Note?) -> String { n.map { $0.title.isEmpty ? "Ohne Titel" : $0.title } ?? "Neue Notiz" }

    /// The open file, and how far to look besides.
    private var contextBar: some View {
        HStack(spacing: 8) {
            Button { if let file { desk.show?(file, page) } } label: {
                Label(name(of: openFile) + (page.map { " · S. \($0)" } ?? ""), systemImage: openFile?.isReadByAssistant == false ? "lock" : openFile?.symbol ?? "doc.text")
                    .lineLimit(1).truncationMode(.middle)
                    .touchHeight(36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.ink)
            .accessibilityLabel("Offene Datei: \(name(of: openFile))\(page.map { ", Seite \($0)" } ?? "")")
            .accessibilityHint("Zeigt sie wieder")
            Spacer(minLength: 0)
            Menu {
                Picker("Wenn die Antwort dort nicht steht", selection: $reach) {
                    Text("Nur diese Datei").tag(Store.Reach.file)
                    Text("Auch andere Dateien zu \(subject.name)").tag(Store.Reach.subject)
                    Text("Auch Dateien aus allen Fächern").tag(Store.Reach.everything)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(reach == .file ? "nur diese" : reach == .subject ? "+ \(subject.name)" : "+ alle Fächer").lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .foregroundStyle(Palette.accent)
                .touchHeight(36)
            }
            .layoutPriority(1)
            .accessibilityLabel("Weitere Dateien: \(reach == .file ? "keine" : reach == .subject ? subject.name : "alle Fächer")")
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 20)
        .frame(maxWidth: 680)
    }

    private var picked: (id: UUID, name: String, symbol: String)? { scopes.first { $0.id == scope } }

    /// "Alle 6 Dateien", or the one file (or subject) to answer from.
    private var scopeMenu: some View {
        Menu {
            Picker("Antworten aus", selection: $scope) {
                Label(allScopes, systemImage: "folder").tag(UUID?.none)
                ForEach(scopes, id: \.id) { s in Label(s.name, systemImage: s.symbol).tag(Optional(s.id)) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: picked?.symbol ?? "folder")
                Text(picked.map { subject.isEverything ? "Nur \($0.name)" : "Nur „\($0.name)“" } ?? allScopes).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(picked == nil ? Palette.muted : Palette.accent)
            .touchHeight(36)
        }
        .accessibilityLabel("Antworten aus: \(picked?.name ?? allScopes)")
        .padding(.horizontal, 24)
        .frame(maxWidth: 680, alignment: .leading)
    }

    /// A source line under an answer: the file opens at that page, on the iPad next to the chat.
    private func open(_ m: ChatMessage, _ i: Int) {
        let ref: SourceRef?
        if let refs = m.refs, refs.count == m.sources.count {
            ref = refs[i]
        } else {
            // Answers from before the places were stored: found by the file's name.
            ref = SourceLink.find(m.sources[i], in: store.notes(for: subject.id)).map { SourceRef(note: $0.note, page: $0.page) }
        }
        guard let ref, let n = store.note(ref.note) else { isGone = true; return }
        focused = false
        if let show = desk.show { show(ref.note, ref.page) } else { store.open(n, page: ref.page, beside: .questions(subject.id)) }
    }

    private func openKept(_ n: Note) {
        focused = false
        if let show = desk.show { show(n.id, nil) } else { store.open(n, beside: .questions(subject.id)) }
    }

    private func send(_ text: String) {
        // Return pressed while an answer is still being written: keep the text instead of losing it.
        guard !store.isAsking, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let q = text
        draft = ""
        Task {
            // Cancelled: the question comes back into the field (unless something new was typed meanwhile).
            if !(await store.ask(q, subject: subject, only: file == nil ? picked?.id : nil, file: file, reach: reach)), draft.isEmpty { draft = q }
        }
    }
}

/// While an answer is being written. The on-device model takes a few seconds, so it can be stopped.
private struct AnsweringRow: View {
    let slow: Bool
    let step: String?
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            if slow {
                Text(step.map { $0 + " …" } ?? "Antwort wird geschrieben …").font(.footnote).foregroundStyle(Palette.muted).lineLimit(2)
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
    let switchedOff: Int
    let everything: Bool
    @Binding var showSettings: Bool

    /// Texts and rules in the core (`AnswerMode`, tested): Apple Intelligence by default where it runs, otherwise
    /// the search with the reason. Devices that can never run the model get no switch.
    private var text: String { store.answerMode.notice(notesCount: notesCount, switchedOff: switchedOff, everything: everything) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: store.usesModel ? "sparkles" : "doc.text.magnifyingglass").foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Antworten einstellen") { showSettings = true }
                    .font(.footnote.weight(.semibold))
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
    /// In the chat over everything: the subject of each source.
    let subjects: [String]
    /// The note it was put into, and the way into one. nil: nothing to keep.
    let kept: Note?
    let keep: (() -> Void)?
    let openKept: (Note) -> Void
    /// The source with this number.
    let open: (Int) -> Void

    /// The strong model marks what matters with **stars**.
    private var shownText: AttributedString {
        guard message.origin == .cloud else { return AttributedString(message.text) }
        return (try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(message.text)
    }

    private func name(_ i: Int, _ source: String) -> String {
        subjects.indices.contains(i) && !subjects[i].isEmpty ? "\(source) · \(subjects[i])" : source
    }

    var body: some View {
        if message.role == .student {
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .accessibilityLabel("Du: \(message.text)")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(shownText)
                    .accessibilityLabel("Antwort: \(message.text)")
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let quotes = message.quotes, quotes.count == message.sources.count {
                    // The student's own lines, to compare with what the model made of them.
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(zip(message.sources, quotes).enumerated()), id: \.offset) { i, pair in
                            Button { open(i) } label: { VStack(alignment: .leading, spacing: 2) {
                                (Text(name(i, pair.0)) + Text(" ") + Text(Image(systemName: "arrow.up.forward"))).font(.caption.weight(.semibold))
                                Text(pair.1.components(separatedBy: "\n").map { "„\($0)“" }.joined(separator: "\n"))
                                    .font(.caption)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            } }
                            .buttonStyle(.plain)
                            .accessibilityHint("Öffnet die Stelle")
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.rule).frame(width: 2) }
                } else if !message.sources.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(message.sources.enumerated()), id: \.offset) { i, s in
                            Button { open(i) } label: { Label(name(i, s), systemImage: "arrow.up.forward").labelStyle(SourceLabel()) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Öffnet die Stelle")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                }
                if message.origin == .model {
                    Text("Apple Intelligence (Beta), aus deinen Dateien. Kann etwas verdrehen: Vergleiche es mit den Zeilen oben.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                } else if message.origin == .cloud {
                    Text("\(message.model ?? "KI"). Nur was eine Nummer hat, stammt aus deinen Dateien. Rechne Wichtiges nach.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                } else if message.origin == .notesAfterModel {
                    Text("Apple Intelligence fand dazu keine belegte Antwort. Das hier hat die Suche gefunden.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                } else if message.origin == .notesAfterModelError {
                    Text("Apple Intelligence konnte gerade nicht antworten. Das hier hat die Suche gefunden.")
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                }
                if let line = message.read?.line(byModel: message.origin == .model || message.origin == .cloud) {
                    Text(line).font(.caption2).foregroundStyle(Palette.muted).monospacedDigit()
                }
                if let kept {
                    Button { openKept(kept) } label: { Label("In der Notiz „\(kept.title.isEmpty ? "Ohne Titel" : kept.title)“", systemImage: "arrow.up.forward").labelStyle(SourceLabel()).lineLimit(1).touchHeight(36) }
                        .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                        .accessibilityHint("Öffnet die Notiz")
                } else if let keep {
                    Button(action: keep) { Label("In eine Notiz", systemImage: "note.text.badge.plus").touchHeight(36) }
                        .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.trailing, 24)
        }
    }
}

/// Older conversations: tap to go on with one, swipe to delete it.
struct HistoryView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let subject: Subject
    let file: UUID?
    /// One was picked.
    var opened: () -> Void = {}
    @State private var deleting: Conversation?

    var body: some View {
        let current = store.currentChat(for: subject.id, file: file)
        NavigationStack {
            List(store.conversations(for: subject.id)) { c in
                Button { store.openChat(c.id, for: subject.id, file: file); opened(); dismiss() } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(c.title).foregroundStyle(Palette.ink).lineLimit(2).multilineTextAlignment(.leading)
                            Text("\(when(c.last)) · \(c.questions == 1 ? "1 Frage" : "\(c.questions) Fragen")" + (c.file.flatMap(store.note).map { " · zu \($0.title.isEmpty ? "Ohne Titel" : $0.title)" } ?? ""))
                                .font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if c.id == current { Image(systemName: "checkmark").foregroundStyle(Palette.accent).accessibilityLabel("geöffnet") }
                    }
                    .contentShape(Rectangle())
                }
                .listRowBackground(Palette.card)
                .swipeActions { if !store.isReadOnly { Button { deleting = c } label: { Label("Löschen", systemImage: "trash") }.tint(Palette.alert) } }
                .contextMenu { if !store.isReadOnly { Button(role: .destructive) { deleting = c } label: { Label("Löschen", systemImage: "trash") } } }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .navigationTitle(subject.isEverything ? "Verlauf" : "Verlauf \(subject.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .alert("Chat löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { c in
                Button("Löschen", role: .destructive) {
                    store.deleteConversation(c.id, for: subject.id)
                    if store.conversations(for: subject.id).isEmpty { dismiss() }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { c in Text("„\(c.title)“ und die Antworten sind dann weg. Deine Dateien bleiben.") }
        }
        .presentationDetents([.medium, .large])
    }

    /// "vor 2 Stunden", "gestern", "vor 3 Wochen"
    private func when(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateTimeStyle = .named
        return f.localizedString(for: min(date, store.now), relativeTo: store.now)
    }
}

/// The name first, then the arrow.
private struct SourceLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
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
                StrongModelSection()
                Section {
                    Toggle("Apple Intelligence nutzen (Beta)", isOn: Binding(
                        get: { store.data.answersWithAppleModel && !availability.isPermanent },
                        set: { store.setAnswersWithAppleModel($0) }))
                        .disabled(availability.isPermanent)
                } footer: {
                    Text("Apple Intelligence schreibt die Antwort aus deinen Dateien, direkt auf deinem Gerät. Deine Dateien gehen dabei nicht ins Internet. Zu jeder Frage sucht die App die passenden Stellen heraus, nur die bekommt das Modell. Jede Antwort nennt die Stellen, aus denen sie stammt. Findet sich kein Beleg, antwortet die Suche. Fragen nach Terminen beantwortet immer die App selbst.")
                }
                Section("Apple Intelligence auf diesem Gerät") {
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
