import Foundation

public enum QuorumStatus: String, Equatable, Sendable {
    case beschlussfaehig
    case nichtBeschlussfaehig
    /// Not enough data to say.
    case unbekannt
}

public struct QuorumResult: Equatable, Sendable {
    public var status: QuorumStatus
    /// Members that had to be present; nil without a minimum or when unknown.
    public var required: Int?
    /// The sentence for the protocol.
    public var sentence: String
    /// What the Satzung asks for, or what is missing.
    public var detail: String
}

public enum Quorum {
    public static func evaluate(_ meeting: Meeting) -> QuorumResult {
        evaluate(rule: meeting.rules.quorum, members: meeting.mitgliederGesamt, present: meeting.anwesend,
                 kind: meeting.kind)
    }

    public static func evaluate(rule: QuorumRule, members: Int?, present: Int?,
                                kind: MeetingKind = .mitgliederversammlung) -> QuorumResult {
        let body = kind.bodyNoun
        guard let present else {
            return QuorumResult(status: .unbekannt, required: nil,
                                sentence: "Die Beschlussfähigkeit ist nicht festgestellt.",
                                detail: "Die Zahl der anwesenden Stimmberechtigten fehlt.")
        }
        let ofMembers: String
        if let members { ofMembers = "\(present) von \(members) \(kind.membersDative)" } else {
            ofMembers = "\(present) anwesenden \(kind.isBoardMeeting ? "Vorstandsmitgliedern" : "Stimmberechtigten")"
        }
        if let members, present > members {
            return QuorumResult(status: .unbekannt, required: nil,
                                sentence: "Die Beschlussfähigkeit ist nicht festgestellt.",
                                detail: "Es sind mehr Anwesende (\(present)) eingetragen als Stimmberechtigte (\(members)).")
        }
        if rule.kind == .keine {
            return QuorumResult(status: .beschlussfaehig, required: nil,
                                sentence: "\(body) ist mit \(ofMembers) beschlussfähig.",
                                detail: "Die Satzung verlangt keine Mindestzahl; jede ordnungsgemäß einberufene Versammlung ist beschlussfähig.")
        }
        guard let required = rule.required(members: members) else {
            return QuorumResult(status: .unbekannt, required: nil,
                                sentence: "Die Beschlussfähigkeit ist nicht festgestellt.",
                                detail: "Für die Satzungsregel fehlt die Gesamtzahl der \(kind.isBoardMeeting ? "Vorstandsmitglieder" : "stimmberechtigten Mitglieder").")
        }
        let need = "Erforderlich sind mindestens \(required) Anwesende (\(rule.description))."
        if present >= required {
            return QuorumResult(status: .beschlussfaehig, required: required,
                                sentence: "\(body) ist mit \(ofMembers) beschlussfähig.", detail: need)
        }
        return QuorumResult(status: .nichtBeschlussfaehig, required: required,
                            sentence: "\(body) ist mit \(ofMembers) nicht beschlussfähig.", detail: need)
    }
}
