import Foundation

/// Something to sort out before the protocol is signed.
public struct Pruefhinweis: Equatable, Identifiable, Sendable {
    public enum Schwere: String, Sendable {
        /// Information the protocol needs.
        case fehlt
        /// Present but worth a second look.
        case pruefen
    }

    public enum Bereich: String, Sendable {
        case stammdaten, anwesenheit, tagesordnung, beschluss
    }

    public var id: String
    public var schwere: Schwere
    public var bereich: Bereich
    public var text: String
    public var itemID: UUID?
    public var resolutionID: UUID?
}

public enum Pruefung {
    public static func hinweise(_ m: Meeting) -> [Pruefhinweis] {
        var out: [Pruefhinweis] = []
        func add(_ id: String, _ s: Pruefhinweis.Schwere, _ b: Pruefhinweis.Bereich, _ text: String,
                 item: UUID? = nil, resolution: UUID? = nil) {
            out.append(Pruefhinweis(id: id, schwere: s, bereich: b, text: text, itemID: item, resolutionID: resolution))
        }
        func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        // Header.
        if blank(m.vereinName) { add("verein", .fehlt, .stammdaten, "Der Name des Vereins fehlt.") }
        if blank(m.ort) { add("ort", .fehlt, .stammdaten, "Der Ort der \(m.kind.isBoardMeeting ? "Sitzung" : "Versammlung") fehlt.") }
        if m.beginn == nil { add("beginn", .fehlt, .stammdaten, "Die Uhrzeit des Beginns fehlt.") }
        if m.ende == nil {
            if let s = m.suggestedEnde {
                add("ende", .fehlt, .stammdaten, "Die Uhrzeit des Endes fehlt. Nach der Aufnahme etwa \(s.text).")
            } else {
                add("ende", .fehlt, .stammdaten, "Die Uhrzeit des Endes fehlt.")
            }
        }
        if let b = m.beginn, let e = m.ende, e <= b {
            add("zeiten", .pruefen, .stammdaten, "Das Ende (\(e.text)) liegt nicht nach dem Beginn (\(b.text)).")
        }
        if blank(m.versammlungsleitung) { add("leitung", .fehlt, .stammdaten, "Wer die \(m.kind.leitungLabel) hatte, fehlt.") }
        if blank(m.protokollfuehrung) { add("protokoll", .fehlt, .stammdaten, "Wer das Protokoll führt, fehlt.") }

        // Attendance and quorum.
        let q = Quorum.evaluate(m)
        switch q.status {
        case .unbekannt:
            add("quorum", .fehlt, .anwesenheit, "Beschlussfähigkeit nicht feststellbar: \(q.detail)")
        case .nichtBeschlussfaehig:
            add("quorum", .pruefen, .anwesenheit,
                "Nach der eingestellten Satzungsregel ist die \(m.kind.isBoardMeeting ? "Sitzung" : "Versammlung") nicht beschlussfähig (\(m.anwesend ?? 0) anwesend, \(q.required ?? 0) nötig). Beschlüsse können dann unwirksam sein.")
        case .beschlussfaehig, .fraglich:
            // .fraglich: the invitation hint below says what to check.
            break
        }
        if m.mitgliederGesamt == nil, m.anwesend != nil, m.rules.quorum.kind == .keine {
            add("mitglieder", .fehlt, .anwesenheit, "Die Gesamtzahl der \(m.kind.isBoardMeeting ? "Vorstandsmitglieder" : "stimmberechtigten Mitglieder") fehlt.")
        }
        switch m.einladung.ordnungsgemaess {
        case .none: add("einladung", .fehlt, .anwesenheit, "Nicht festgehalten, ob form- und fristgerecht eingeladen wurde.")
        case .some(false):
            add("einladung", .pruefen, .anwesenheit, "Die Einladung ist als nicht ordnungsgemäß vermerkt. Beschlüsse einer nicht ordnungsgemäß einberufenen Versammlung können unwirksam sein – bitte mit dem Vorstand klären. Im Protokoll steht deshalb keine Feststellung der Beschlussfähigkeit.")
        case .some(true):
            if m.einladung.date == nil { add("einladungsdatum", .fehlt, .anwesenheit, "Das Datum der Einladung fehlt.") }
        }
        if let d = m.einladung.date, d > m.date {
            add("einladungsdatum", .pruefen, .anwesenheit, "Die Einladung ist auf einen Tag nach der Versammlung datiert.")
        }

        // Recording and transcript.
        if let rec = m.recording {
            if rec.recovered {
                add("wiederhergestellt", .pruefen, .anwesenheit,
                    "Die Aufnahme wurde wiederhergestellt, nachdem die App während der Aufnahme beendet wurde. Was danach gesagt wurde, fehlt in der Abschrift.")
            }
            for (k, gap) in rec.gaps.enumerated() {
                let how = gap.pausedSeconds.map { " für etwa \(GermanFormat.duration($0))" } ?? ""
                add("luecke-\(k)", .pruefen, .anwesenheit,
                    "Die Aufnahme war bei \(GermanFormat.elapsed(gap.atSeconds))\(how) unterbrochen. Was in dieser Zeit gesagt wurde, fehlt in der Abschrift.")
            }
        }
        if !m.untranscribedChunks.isEmpty {
            let n = m.untranscribedChunks.count
            let total = max(m.transcriptChunkCount, n)
            add("abschrift", .pruefen, .anwesenheit,
                "\(n) von \(total) Abschnitten der Aufnahme wurden nicht erkannt (ab \(m.untranscribedChunks.map { GermanFormat.elapsed($0.start) }.prefix(3).joined(separator: ", "))\(n > 3 ? " …" : "")). Erneut versuchen oder dort selbst nachtragen.")
        }

        // Agenda.
        if m.agenda.isEmpty { add("tagesordnung", .fehlt, .tagesordnung, "Die Tagesordnung ist leer.") }
        for item in m.agenda {
            let name = "\(item.label) „\(item.title)“"
            if blank(item.title) { add("titel-\(item.id)", .fehlt, .tagesordnung, "\(item.label) hat keinen Titel.", item: item.id) }
            if blank(item.notes) && item.resolutions.isEmpty {
                add("notizen-\(item.id)", .fehlt, .tagesordnung, "Zu \(name) steht noch nichts im Protokoll.", item: item.id)
            } else if item.summarySource == .geraetemodell || item.summarySource == .auszug {
                add("entwurf-\(item.id)", .pruefen, .tagesordnung, "Der Text zu \(name) ist ein automatischer Entwurf. Bitte lesen und anpassen.", item: item.id)
            }
            if !item.drafts.isEmpty {
                let n = item.drafts.count
                add("vorschlag-\(item.id)", .fehlt, .beschluss,
                    n == 1 ? "Zu \(name) gibt es einen erkannten Beschluss, der noch nicht bestätigt ist."
                        : "Zu \(name) gibt es \(n) erkannte Beschlüsse, die noch nicht bestätigt sind.", item: item.id)
            }
            for (k, r) in item.resolutions.enumerated() {
                out.append(contentsOf: resolutionHints(r, index: k + 1, item: item, name: name, meeting: m))
            }
        }
        return out
    }

    static func resolutionHints(_ r: Resolution, index: Int, item: AgendaItem, name: String, meeting m: Meeting) -> [Pruefhinweis] {
        var out: [Pruefhinweis] = []
        let label = item.resolutions.count > 1 ? "\(r.kind.title) \(index) unter \(name)" : "\(r.kind.title) unter \(name)"
        func add(_ key: String, _ s: Pruefhinweis.Schwere, _ text: String) {
            out.append(Pruefhinweis(id: "\(key)-\(r.id)", schwere: s, bereich: .beschluss, text: text, itemID: item.id, resolutionID: r.id))
        }
        if r.antragstext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && r.kind != .wahl {
            add("antrag", .fehlt, "\(label): Der Antragstext fehlt.")
        }
        let eval = VoteEvaluator.evaluate(r, in: m)
        switch r.votes.mode {
        case .offen: add("stimmen", .fehlt, "\(label): Das Abstimmungsergebnis fehlt.")
        case .gezaehlt where !r.votes.isComplete: add("stimmen", .fehlt, "\(label): Ja- oder Nein-Stimmen fehlen.")
        default: break
        }
        for (k, issue) in eval.issues.enumerated() { add("stimmen-\(k)", .pruefen, "\(label): \(issue)") }
        if let declared = r.result, let computed = eval.decision.outcome, declared != computed {
            add("ergebnis", .pruefen, "\(label): Verkündet wurde „\(declared.rawValue)“, nach den Stimmen und der Satzungsregel wäre der Antrag \(computed.rawValue) (\(eval.requirement)).")
        }
        if r.kind == .entlastung, let total = r.votes.totalCast, let present = m.anwesend, total >= present,
           (r.votes.abstain ?? 0) == 0 {
            // Everyone present voted, so the board members probably did too.
            add("stimmverbot", .pruefen, "\(label): Alle Anwesenden haben abgestimmt. Vorstandsmitglieder dürfen bei ihrer eigenen Entlastung nicht mitstimmen (§ 34 BGB).")
        }
        if r.kind == .zweckaenderung || r.kind == .aufloesung, m.kind.isBoardMeeting {
            add("mv-vorbehalt", .pruefen, "\(label): Darüber entscheidet die Mitgliederversammlung, nicht der Vorstand.")
        }
        if r.kind == .wahl {
            if r.kandidat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                add("kandidat", .fehlt, "\(label): Wer gewählt wurde, fehlt.")
            }
            let outcome = r.result ?? eval.decision.outcome
            if outcome == .angenommen && r.wahlAngenommen == nil {
                add("annahme", .fehlt, "\(label): Ob die gewählte Person die Wahl annimmt, fehlt.")
            }
        }
        if r.kind == .satzungsaenderung && m.kind.isBoardMeeting {
            add("satzung-vorstand", .pruefen, "\(label): Satzungsänderungen beschließt in der Regel die Mitgliederversammlung, nicht der Vorstand.")
        }
        return out
    }
}
