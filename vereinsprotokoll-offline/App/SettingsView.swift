import SwiftUI
import VereinsprotokollCore

/// The club's defaults and the rules of its Satzung. New meetings copy them.
struct SettingsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                LabeledField(label: "Name des Vereins", placeholder: "z. B. Kleingartenverein Am Mühlbach e.V.",
                             text: $store.settings.vereinName)
                LabeledField(label: "Üblicher Versammlungsort", placeholder: "z. B. Vereinsheim, Am Mühlbach 12",
                             text: $store.settings.ort)
                LabeledField(label: "Versammlungsleitung", placeholder: "meist die oder der Vorsitzende",
                             text: $store.settings.versammlungsleitung)
                LabeledField(label: "Protokollführung", placeholder: "Ihr Name", text: $store.settings.protokollfuehrung)
            } header: {
                Text("Ihr Verein")
            } footer: {
                Text("Wird in jede neue Versammlung übernommen.")
            }

            Section {
                QuorumPicker(rule: $store.settings.mitglieder.quorum)
            } header: {
                Text("Beschlussfähigkeit der Mitgliederversammlung")
            } footer: {
                Text("Steht dazu nichts in Ihrer Satzung, ist jede ordnungsgemäß einberufene Versammlung beschlussfähig, egal wie viele kommen.")
            }

            Section {
                QuorumPicker(rule: $store.settings.vorstandQuorum)
            } header: {
                Text("Beschlussfähigkeit des Vorstands")
            } footer: {
                Text("Gilt für Vorstandssitzungen. Steht in Ihrer Satzung etwas dazu, tragen Sie es hier ein; oft ist es „mehr als die Hälfte“. Solange nichts eingetragen ist, stellt die App die Beschlussfähigkeit des Vorstands nicht fest.")
            }

            Section {
                Picker("Beschlüsse und Wahlen", selection: $store.settings.mitglieder.beschluss.basis) {
                    Text("Mehrheit der abgegebenen Stimmen").tag(MajorityBasis.abgegebeneStimmen)
                    Text("Mehrheit der Anwesenden").tag(MajorityBasis.anwesendeStimmberechtigte)
                }
                Picker("Satzungsänderung", selection: $store.settings.mitglieder.satzungsaenderung.requirement) {
                    ForEach(MajorityRequirement.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("gezählt von", selection: $store.settings.mitglieder.satzungsaenderung.basis) {
                    Text("den abgegebenen Stimmen").tag(MajorityBasis.abgegebeneStimmen)
                    Text("den Anwesenden").tag(MajorityBasis.anwesendeStimmberechtigte)
                }
                Picker("Zweckänderung", selection: $store.settings.mitglieder.zweckaenderung.requirement) {
                    ForEach(MajorityRequirement.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Auflösung des Vereins", selection: $store.settings.mitglieder.aufloesung.requirement) {
                    ForEach(MajorityRequirement.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Mehrheiten")
            } footer: {
                Text("Ohne eigene Regel in der Satzung gilt: Ein Antrag braucht mehr Ja- als Nein-Stimmen, Enthaltungen zählen nicht (§ 32 BGB). Eine Satzungsänderung braucht drei Viertel der abgegebenen Stimmen (§ 33 BGB), eine Änderung des Vereinszwecks die Zustimmung aller Mitglieder, nicht erschienene schriftlich (§ 33 Abs. 1 S. 2 BGB), die Auflösung drei Viertel der abgegebenen Stimmen (§ 41 BGB). Bei „Mehrheit der Anwesenden“ wirkt jede Enthaltung wie eine Nein-Stimme.")
            }

            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Abschrift")
                        .font(.subheadline.weight(.semibold))
                    Text(Transcriber.onDeviceAvailable
                         ? "Deutsche Sprache wird auf diesem Gerät ohne Internet erkannt."
                         : "Dieses Gerät kann Deutsch nicht ohne Internet erkennen. Sie schreiben die Notizen selbst, die Aufnahme können Sie dabei anhören.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Zusammenfassungen")
                        .font(.subheadline.weight(.semibold))
                    Text(Summarizer.statusText)
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            } header: {
                Text("Auf diesem Gerät")
            } footer: {
                Text("Aufnahmen, Abschriften und Protokolle bleiben auf diesem Gerät. Die App hat keinen Server, kein Konto und sendet nichts ins Internet. Aufnahmen sind von iCloud-Backups ausgenommen. Sie finden sie in der Dateien-App unter „Auf meinem iPhone › Vereinsprotokoll › Aufnahmen“.")
            }

            Section {
                Text("Die Regeln oben sind die gesetzlichen Grundregeln. Was in Ihrer Satzung steht, geht vor. Die App ersetzt keine Rechtsberatung.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
