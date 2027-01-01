import SwiftUI
import UniformTypeIdentifiers
import FaecherCore

/// Connect Moodle or WebUntis through their iCal export link, or open an .ics file.
struct ImportView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pickFile = false
    @State private var isRemovingFiles = false

    var body: some View {
        NavigationStack {
            Form {
                if store.moodle == nil {
                    Section {
                        Button {
                            dismiss()
                            Task { try? await Task.sleep(for: .milliseconds(600)); store.showsMoodle = true }
                        } label: { Label("Bei Moodle anmelden", systemImage: "person.badge.key").fontWeight(.semibold) }
                            .disabled(store.isReadOnly || store.isSample)
                    } footer: { Text("Am einfachsten: Einmal anmelden, dann kommen Abgaben und Dateien von selbst. Oder füge unten nur den Link des Kalenders ein.") }
                }
                CalendarLinkSection(feed: .first, title: "Moodle", hint: "Abgaben, Tests und Klausuren.")
                CalendarLinkSection(feed: .second, title: "Stundenplan", hint: "Aus WebUntis oder vom Kalender deiner Uni, zum Beispiel TUMonline. Stunden erscheinen in „Termine“ zu ihrer Uhrzeit, auch Ausfälle und andere Räume.")
                if let msg = store.importMessage {
                    Section { Text(msg).font(.subheadline).foregroundStyle(Palette.ink) }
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
                        "Der Link enthält vor allem deinen Stundenplan. Klausuren und Hausaufgaben kommen nur mit, wenn deine Schule sie in WebUntis einträgt.",
                    ])
                    HowTo(title: "Uni", steps: [
                        "Im Campus-System deinen Terminkalender oder Stundenplan öffnen.",
                        "Nach „Kalender abonnieren“, „Veröffentlichen“ oder „iCal“ suchen und den Link kopieren.",
                        "Gibt es nur eine Datei (.ics), öffne sie unten. Sie wird dann nicht von selbst aktualisiert.",
                    ])
                }

                Section {
                    Button("Stattdessen .ics-Datei öffnen") { pickFile = true }
                    if store.data.calendarLessons.contains(where: { $0.feed == .file }) {
                        Button("Stunden aus Dateien entfernen", role: .destructive) { isRemovingFiles = true }
                            .disabled(store.isReadOnly)
                            .confirmationDialog("Stunden aus Dateien entfernen?", isPresented: $isRemovingFiles, titleVisibility: .visible) {
                                Button("Entfernen", role: .destructive) { store.removeCalendar(.file) }
                                Button("Abbrechen", role: .cancel) {}
                            } message: { Text("Alle Stunden und kommenden Termine, die aus .ics-Dateien kamen, verschwinden. Was aus den Links kommt oder von dir ist, bleibt.") }
                    }
                } footer: {
                    Text("Termine werden Fächern anhand ihres Namens zugeordnet. Beim nächsten Import werden geänderte Termine angepasst, nicht doppelt angelegt. Die Links bleiben auf deinem Gerät.")
                }
            }
            .paperForm()
            .navigationTitle("Kalender verbinden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .onAppear { store.importMessage = nil }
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

/// One calendar link: paste it, load it, take it out again.
private struct CalendarLinkSection: View {
    @Environment(Store.self) private var store
    let feed: CalendarFeed
    let title: String
    let hint: String
    @State private var link = ""
    @State private var isRemoving = false

    private var saved: String? { store.calendarLink(feed) }
    private var typed: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Section {
            TextField("https://… oder webcal://…", text: $link, axis: .vertical)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button { Task { await store.importCalendar(from: link, feed: feed) } } label: {
                HStack {
                    Text(saved != nil && saved == typed ? "Jetzt aktualisieren" : "Laden")
                    if store.isImporting { Spacer(); ProgressView() }
                }
            }
            .disabled(typed.isEmpty || store.isImporting || store.isReadOnly)
            if saved != nil {
                Button("Link entfernen", role: .destructive) { isRemoving = true }
                    .disabled(store.isImporting || store.isReadOnly)
                    .confirmationDialog("Link entfernen?", isPresented: $isRemoving, titleVisibility: .visible) {
                        Button("Entfernen", role: .destructive) { store.removeCalendar(feed); link = "" }
                        Button("Abbrechen", role: .cancel) {}
                    } message: { Text("Die Stunden und die kommenden Termine aus diesem Kalender verschwinden. Erledigtes bleibt.") }
            }
        } header: {
            Text(title)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(hint)
                if saved != nil, let last = store.lastImport(feed) {
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        Text("Zuletzt aktualisiert \(AutoRefresh.agoLabel(last, now: store.now, schedule: store.schedule)). Neues holt die App von selbst, \(feed == .second ? "an Schultagen etwa jede Stunde" : "etwa alle 6 Stunden").")
                    }
                }
                if store.failedImports.contains(feed) { Text("Der letzte Versuch hat nicht geklappt. Bis dahin gilt der alte Stand.").foregroundStyle(Palette.alert) }
            }
        }
        .onAppear { link = saved ?? "" }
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
