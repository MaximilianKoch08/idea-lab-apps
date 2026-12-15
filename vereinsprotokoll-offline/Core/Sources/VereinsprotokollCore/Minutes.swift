import Foundation

public struct ProtocolFact: Equatable, Sendable {
    public var label: String
    public var value: String
}

public struct ProtocolResolution: Equatable, Sendable {
    /// "Beschluss", "Satzungsänderung", "Wahl", "Entlastung"
    public var kindLabel: String
    /// "Antrag: …" or, for elections, "Zur Wahl: …"
    public var antrag: String
    /// "Abstimmung: 18 Ja, 2 Nein, 1 Enthaltung – angenommen"
    public var voteLine: String
    /// Further lines: required majority, acceptance of an election.
    public var extraLines: [String]
    public var isRejected: Bool
}

public struct ProtocolSignature: Equatable, Sendable {
    public var role: String
    public var name: String
}

public enum ProtocolBlock: Equatable, Sendable {
    case title(String)
    case subtitle(String)
    case facts([ProtocolFact])
    case heading(String)
    case agendaList([String])
    case topHeading(number: Int, title: String)
    case paragraph(String)
    case resolution(ProtocolResolution)
    case closing(String)
    case signatures([ProtocolSignature])
}

public struct ProtocolDocument: Equatable, Sendable {
    public var title: String
    /// Without extension, no umlauts: "Protokoll-Jahreshauptversammlung-2026-03-13".
    public var fileName: String
    public var blocks: [ProtocolBlock]

    /// The whole protocol as plain text (for e-mail or the clipboard).
    public var plainText: String {
        var out: [String] = []
        for b in blocks {
            switch b {
            case .title(let t): out.append(t.uppercased())
            case .subtitle(let t): out.append(t); out.append("")
            case .facts(let facts):
                for f in facts { out.append("\(f.label): \(f.value)") }
                out.append("")
            case .heading(let h): out.append(h.uppercased()); out.append("")
            case .agendaList(let items):
                out.append(contentsOf: items)
                out.append("")
            case .topHeading(let n, let t): out.append("TOP \(n): \(t)")
            case .paragraph(let p): out.append(p); out.append("")
            case .resolution(let r):
                out.append("\(r.kindLabel). \(r.antrag)")
                out.append(r.voteLine)
                out.append(contentsOf: r.extraLines)
                out.append("")
            case .closing(let c): out.append(c); out.append("")
            case .signatures(let sigs):
                out.append("")
                for s in sigs {
                    out.append("______________________________")
                    out.append("Ort, Datum, Unterschrift – \(s.role)" + (s.name.isEmpty ? "" : ": \(s.name)"))
                    out.append("")
                }
            }
        }
        while out.last == "" { out.removeLast() }
        return out.joined(separator: "\n") + "\n"
    }
}

/// Lays out a meeting as minutes in the usual German form: header, attendance and quorum, agenda, course of the
/// meeting with resolutions, end, signatures. Only confirmed resolutions are printed.
public enum MinutesRenderer {
    public static let missing = "—"

    public static func render(_ m: Meeting) -> ProtocolDocument {
        var blocks: [ProtocolBlock] = []
        let isBoard = m.kind.isBoardMeeting
        blocks.append(.title(m.kind.protocolTitle))
        let verein = m.vereinName.trimmingCharacters(in: .whitespacesAndNewlines)
        blocks.append(.subtitle(verein.isEmpty ? "Verein (Name fehlt)" : verein))

        func orMissing(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? missing : t
        }
        blocks.append(.facts([
            ProtocolFact(label: "Datum", value: GermanFormat.longDate(m.date)),
            ProtocolFact(label: "Ort", value: orMissing(m.ort)),
            ProtocolFact(label: "Beginn", value: m.beginn?.text ?? missing),
            ProtocolFact(label: "Ende", value: m.ende?.text ?? missing),
            ProtocolFact(label: m.kind.leitungLabel, value: orMissing(m.versammlungsleitung)),
            ProtocolFact(label: "Protokollführung", value: orMissing(m.protokollfuehrung)),
        ]))

        // Attendance, invitation, quorum.
        blocks.append(.heading("Anwesenheit und Beschlussfähigkeit"))
        var attendance: String
        if let present = m.anwesend {
            if let total = m.mitgliederGesamt {
                attendance = "Anwesend sind \(present) von \(total) \(m.kind.membersDative)"
            } else {
                attendance = "Anwesend sind \(present) \(isBoard ? "Vorstandsmitglieder" : "stimmberechtigte Mitglieder")"
            }
            attendance += isBoard ? "." : " (siehe Anwesenheitsliste)."
        } else {
            attendance = "Die Zahl der Anwesenden ist nicht festgehalten."
        }
        let guestNames = m.gaesteNamen.trimmingCharacters(in: .whitespacesAndNewlines)
        if let g = m.gaesteAnzahl, g > 0 {
            attendance += " Gäste: \(g)" + (guestNames.isEmpty ? "." : " (\(guestNames)).")
        } else if !guestNames.isEmpty {
            attendance += " Gäste: \(guestNames)."
        }
        blocks.append(.paragraph(attendance))
        blocks.append(.paragraph(invitationSentence(m)))
        let q = Quorum.evaluate(m)
        var quorumText = q.sentence
        if q.status != .beschlussfaehig || m.rules.quorum.kind != .keine { quorumText += " " + q.detail }
        blocks.append(.paragraph(quorumText))

        // Agenda.
        blocks.append(.heading("Tagesordnung"))
        if m.agenda.isEmpty {
            blocks.append(.paragraph("Keine Tagesordnung erfasst."))
        } else {
            blocks.append(.agendaList(m.agenda.map { "TOP \($0.number)  \($0.title)" }))
        }

        // Course of the meeting.
        if !m.agenda.isEmpty { blocks.append(.heading("Verlauf und Beschlüsse")) }
        for item in m.agenda {
            blocks.append(.topHeading(number: item.number, title: item.title))
            let notes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty {
                for para in notes.components(separatedBy: "\n\n") {
                    let p = para.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !p.isEmpty { blocks.append(.paragraph(p)) }
                }
            } else if item.resolutions.isEmpty {
                blocks.append(.paragraph("Ohne Aussprache."))
            }
            for r in item.resolutions { blocks.append(.resolution(resolution(r, in: m))) }
        }

        blocks.append(.closing("\(m.kind.endLabel): \(m.ende?.text ?? "_____ Uhr")"))
        blocks.append(.signatures([
            ProtocolSignature(role: m.kind.leitungLabel, name: m.versammlungsleitung.trimmingCharacters(in: .whitespaces)),
            ProtocolSignature(role: "Protokollführung", name: m.protokollfuehrung.trimmingCharacters(in: .whitespaces)),
        ]))

        let fileName = "Protokoll-" + GermanFormat.fileSafe(m.kind.title) + "-" + isoDay(m.date)
        return ProtocolDocument(title: m.kind.protocolTitle, fileName: fileName, blocks: blocks)
    }

    static func isoDay(_ d: Date) -> String {
        let s = GermanFormat.shortDate(d).split(separator: ".")
        return s.count == 3 ? "\(s[2])-\(s[1])-\(s[0])" : "datum"
    }

    static func invitationSentence(_ m: Meeting) -> String {
        let to = m.kind.isBoardMeeting ? "Zur Sitzung" : "Zur Versammlung"
        let when = m.einladung.date.map { " am \(GermanFormat.shortDate($0))" } ?? ""
        switch m.einladung.ordnungsgemaess {
        case .some(true): return "\(to) wurde\(when) form- und fristgerecht eingeladen."
        case .some(false):
            return "Die Einladung\(when.isEmpty ? "" : " vom" + when.dropFirst(3)) war nicht form- und fristgerecht."
        case .none:
            if when.isEmpty { return "Ob form- und fristgerecht eingeladen wurde, ist nicht festgehalten." }
            return "\(to) wurde\(when) eingeladen."
        }
    }

    public static func resolution(_ r: Resolution, in m: Meeting) -> ProtocolResolution {
        let text = r.antragstext.trimmingCharacters(in: .whitespacesAndNewlines)
        var antrag: String
        var extra: [String] = []
        switch r.kind {
        case .wahl:
            let name = r.kandidat.trimmingCharacters(in: .whitespacesAndNewlines)
            antrag = text.isEmpty ? "Zur Wahl: \(name.isEmpty ? missing : name)" : text
            if !name.isEmpty, !text.isEmpty, !text.contains(name) { antrag += " (\(name))" }
            let outcome = r.result ?? VoteEvaluator.evaluate(r, in: m).decision.outcome
            if outcome == .angenommen {
                let who = name.isEmpty ? "Die gewählte Person" : name
                switch r.wahlAngenommen {
                case .some(true): extra.append("\(who) nimmt die Wahl an.")
                case .some(false): extra.append("\(who) nimmt die Wahl nicht an.")
                case .none: break
                }
            }
        default:
            antrag = text.isEmpty ? missing : text
        }
        if !text.isEmpty || r.kind != .wahl { antrag = "Antrag: " + antrag }
        if r.kind == .satzungsaenderung {
            extra.insert("Erforderliche Mehrheit: \(m.rules.satzungsaenderung.description).", at: 0)
        }
        let outcome = r.result ?? VoteEvaluator.evaluate(r, in: m).decision.outcome
        return ProtocolResolution(kindLabel: r.kind.title, antrag: antrag, voteLine: VoteText.line(r, in: m),
                                  extraLines: extra, isRejected: outcome == .abgelehnt)
    }
}
