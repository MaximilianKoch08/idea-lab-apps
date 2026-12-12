import SwiftUI
import UniformTypeIdentifiers
import FaecherCore

/// Connect Moodle or WebUntis through their iCal export link, or open an .ics file.
struct ImportView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var pickFile = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://… oder webcal://…", text: $link, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await store.importCalendar(from: link) }
                    } label: {
                        HStack {
                            Text(store.data.calendarURL == link.trimmingCharacters(in: .whitespaces) ? "Jetzt aktualisieren" : "Termine holen")
                            if store.isImporting { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || store.isImporting)
                } header: {
                    Text("Kalender-Link")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let msg = store.importMessage {
                            Text(msg).foregroundStyle(Palette.ink)
                        }
                        if store.data.calendarURL != nil, let last = store.data.lastImport {
                            TimelineView(.periodic(from: .now, by: 60)) { _ in
                                Text("Zuletzt aktualisiert \(AutoRefresh.agoLabel(last, now: store.now, schedule: store.schedule)). Die App holt neue Termine von selbst, höchstens alle 6 Stunden.")
                            }
                        }
                    }
                }

                Section("So findest du den Link") {
                    HowTo(title: "Moodle", steps: [
                        "Kalender öffnen, unten „Kalender exportieren“ (oder „Kalender importieren oder exportieren“).",
                        "„Alle Kurse“ und „Letzte und nächste 60 Tage“ wählen.",
                        "„Kalender-URL abfragen“ und den Link hier einfügen.",
                    ])
                    HowTo(title: "WebUntis", steps: [
                        "Im Browser anmelden, oben rechts auf deinen Namen, dann „Freigaben“.",
                        "Den iCal-Link anlegen, kopieren und hier einfügen.",
                        "Der Link enthält vor allem deinen Stundenplan. Die Stunden lässt die App weg. Klausuren und Hausaufgaben kommen nur mit, wenn deine Schule sie in WebUntis einträgt.",
                    ])
                }

                Section {
                    Button("Stattdessen .ics-Datei öffnen") { pickFile = true }
                } footer: {
                    Text("Termine werden Fächern anhand ihres Namens zugeordnet. Beim nächsten Import werden geänderte Termine angepasst, nicht doppelt angelegt. Der Link bleibt auf deinem Gerät.")
                }
            }
            .navigationTitle("Kalender verbinden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .onAppear {
                link = store.data.calendarURL ?? ""
                store.importMessage = nil
            }
            .fileImporter(isPresented: $pickFile, allowedContentTypes: [UTType(filenameExtension: "ics") ?? .data, .calendarEvent, .text]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    store.importText(text)
                } else {
                    store.importMessage = "Die Datei ließ sich nicht lesen."
                }
            }
        }
    }
}

private struct HowTo: View {
    let title: String
    let steps: [String]

    var body: some View {
        DisclosureGroup(title) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").font(.system(.footnote, design: .monospaced)).foregroundStyle(Palette.muted)
                        Text(s).font(.footnote)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
}
