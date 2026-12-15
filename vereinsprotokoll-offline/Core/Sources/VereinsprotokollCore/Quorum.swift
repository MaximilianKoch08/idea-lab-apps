import Foundation

public enum QuorumStatus: String, Equatable, Sendable {
    case beschlussfaehig
    case nichtBeschlussfaehig
    /// Enough people were there, but the invitation is marked as not proper: no plain "beschlussfähig".
    case fraglich
    /// Not enough data to say.
    case unbekannt
}

public struct QuorumResult: Equatable, Sendable {
    public var status: QuorumStatus
    /// Members that had to be present; nil without a minimum or when unknown.
    public var required: Int?
    /// The sentence for the protocol (past tense, like the rest of the minutes).
    public var sentence: String
    /// What the Satzung asks for, or what is missing.
    public var detail: String
}

public enum Quorum {
    public static func evaluate(_ meeting: Meeting) -> QuorumResult {
        var r = evaluate(rule: meeting.rules.quorum, members: meeting.mitgliederGesamt, present: meeting.anwesend,
                         kind: meeting.kind)
        if meeting.einladung.ordnungsgemaess == false && r.status == .beschlussfaehig {
            let place = meeting.kind.isBoardMeeting ? "Sitzung" : "Versammlung"
            r.status = .fraglich
            r.sentence = "Die Einladung zur \(place) war nicht form- und fristgerecht; ob wirksam beschlossen werden konnte, ist zu prüfen."
        }
        return r
    }

    public static func evaluate(rule: QuorumRule, members: Int?, present: Int?,
                                kind: MeetingKind = .mitgliederversammlung) -> QuorumResult {
        let body = kind.bodyNoun
        guard let present else {
            return QuorumResult(status: .unbekannt, required: nil,
                                sentence: "Die Beschlussfähigkeit wurde nicht festgestellt.",
                                detail: "Die Zahl der anwesenden Stimmberechtigten fehlt.")
        }
        let ofMembers: String
        if let members { ofMembers = "\(present) von \(members) \(kind.membersDative)" } else {
            ofMembers = "\(present) anwesenden \(kind.isBoardMeeting ? "Vorstandsmitgliedern" : "Stimmberechtigten")"
        }
        if let members, present > members {
            return QuorumResult(status: .unbekannt, required: nil,
                                sentence: "Die Beschlussfähigkeit wurde nicht festgestellt.",
                                detail: "Es sind mehr Anwesende (\(present)) eingetragen als Stimmberechtigte (\(members)).")
        }
        switch rule.kind {
        case .keine:
            return QuorumResult(status: .beschlussfaehig, required: nil,
                                sentence: "\(body) war mit \(ofMembers) beschlussfähig.",
                                detail: "Die Satzung verlangt keine Mindestzahl; eine ordnungsgemäß einberufene Versammlung ist dann beschlussfähig.")
        case .nichtFestgelegt:
            let place = kind.isBoardMeeting ? "Beschlussfähigkeit des Vorstands" : "Beschlussfähigkeit der Mitgliederversammlung"
            return QuorumResult(status: .unbekannt, required: nil,
                                sentence: "Die Beschlussfähigkeit wurde nicht festgestellt.",
                                detail: "Die Regel Ihrer Satzung ist noch nicht eingetragen (Einstellungen › \(place)). Bitte Satzungsregel eintragen.")
        case .mindestanzahl, .prozent, .mehrAlsHaelfte:
            break
        }
        guard let required = rule.required(members: members) else {
            return QuorumResult(status: .unbekannt, required: nil,
                                sentence: "Die Beschlussfähigkeit wurde nicht festgestellt.",
                                detail: "Für die Satzungsregel fehlt die Gesamtzahl der \(kind.isBoardMeeting ? "Vorstandsmitglieder" : "stimmberechtigten Mitglieder").")
        }
        let need = "Erforderlich waren mindestens \(required) Anwesende (\(rule.description))."
        if present >= required {
            return QuorumResult(status: .beschlussfaehig, required: required,
                                sentence: "\(body) war mit \(ofMembers) beschlussfähig.", detail: need)
        }
        return QuorumResult(status: .nichtBeschlussfaehig, required: required,
                            sentence: "\(body) war mit \(ofMembers) nicht beschlussfähig.", detail: need)
    }
}
