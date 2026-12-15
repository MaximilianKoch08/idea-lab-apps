import Foundation

// MARK: - Quorum rule (Beschlussfähigkeit)

public enum QuorumKind: String, Codable, CaseIterable, Sendable {
    /// The Satzung sets no minimum: every properly called meeting can decide (the BGB default).
    case keine
    /// At least `value` members present.
    case mindestanzahl
    /// At least `value` percent of the members present.
    case prozent
    /// More than half of the members present.
    case mehrAlsHaelfte
    /// The rule has not been entered yet: the app cannot say whether the meeting could decide.
    case nichtFestgelegt

    public var title: String {
        switch self {
        case .nichtFestgelegt: return "Nicht festgelegt"
        case .keine: return "Keine Mindestzahl"
        case .mindestanzahl: return "Mindestens eine feste Zahl"
        case .prozent: return "Mindestens ein Anteil in Prozent"
        case .mehrAlsHaelfte: return "Mehr als die Hälfte"
        }
    }
}

public struct QuorumRule: Codable, Equatable, Sendable {
    public var kind: QuorumKind
    /// Count for `.mindestanzahl`, percent for `.prozent`, ignored otherwise.
    public var value: Int

    public init(kind: QuorumKind = .keine, value: Int = 0) {
        self.kind = kind
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.value(.kind, .keine)
        value = c.value(.value, 0)
    }

    public static let keine = QuorumRule()
    public static func mindestens(_ n: Int) -> QuorumRule { QuorumRule(kind: .mindestanzahl, value: n) }
    public static func prozent(_ p: Int) -> QuorumRule { QuorumRule(kind: .prozent, value: p) }
    public static let mehrAlsHaelfte = QuorumRule(kind: .mehrAlsHaelfte)
    public static let nichtFestgelegt = QuorumRule(kind: .nichtFestgelegt)

    /// Members that must be present, or nil when there is no minimum / the member count is needed but unknown.
    public func required(members: Int?) -> Int? {
        switch kind {
        case .keine, .nichtFestgelegt: return nil
        case .mindestanzahl: return max(0, value)
        case .prozent:
            guard let members else { return nil }
            let p = min(max(value, 0), 100)
            return (members * p + 99) / 100
        case .mehrAlsHaelfte:
            guard let members else { return nil }
            return members / 2 + 1
        }
    }

    /// Plain description for settings and the protocol ("mindestens 25 % der Mitglieder").
    public var description: String {
        switch kind {
        case .keine: return "ohne Mindestzahl beschlussfähig"
        case .mindestanzahl: return "beschlussfähig ab \(value) anwesenden Stimmberechtigten"
        case .prozent: return "beschlussfähig ab \(value) % der Stimmberechtigten"
        case .mehrAlsHaelfte: return "beschlussfähig, wenn mehr als die Hälfte anwesend ist"
        case .nichtFestgelegt: return "Satzungsregel nicht eingetragen"
        }
    }
}

// MARK: - Majority rule

public enum MajorityRequirement: String, Codable, CaseIterable, Sendable {
    /// More yes than no.
    case einfach
    case zweiDrittel
    case dreiViertel
    /// Consent of all members, those absent in writing (BGB § 33 Abs. 1 S. 2 for a change of purpose).
    case alleMitglieder

    public var title: String {
        switch self {
        case .einfach: return "Einfache Mehrheit"
        case .zweiDrittel: return "Zwei Drittel"
        case .dreiViertel: return "Drei Viertel"
        case .alleMitglieder: return "Zustimmung aller Mitglieder"
        }
    }

    /// Nil for the simple majority (strictly more than half), otherwise "at least numerator / denominator".
    public var fraction: (numerator: Int, denominator: Int)? {
        switch self {
        case .einfach, .alleMitglieder: return nil
        case .zweiDrittel: return (2, 3)
        case .dreiViertel: return (3, 4)
        }
    }

    /// "drei Viertel" for sentences.
    public var phrase: String {
        switch self {
        case .einfach: return "mehr als die Hälfte"
        case .zweiDrittel: return "zwei Drittel"
        case .dreiViertel: return "drei Viertel"
        case .alleMitglieder: return "die Zustimmung aller Mitglieder"
        }
    }
}

public enum MajorityBasis: String, Codable, CaseIterable, Sendable {
    /// Yes and no votes; abstentions do not count (BGB § 32 as read by the BGH).
    case abgegebeneStimmen
    /// All voting members present; an abstention then works like a no.
    case anwesendeStimmberechtigte

    public var title: String {
        switch self {
        case .abgegebeneStimmen: return "der abgegebenen Stimmen"
        case .anwesendeStimmberechtigte: return "der anwesenden Stimmberechtigten"
        }
    }
}

public struct MajorityRule: Codable, Equatable, Sendable {
    public var requirement: MajorityRequirement
    public var basis: MajorityBasis

    public init(requirement: MajorityRequirement = .einfach, basis: MajorityBasis = .abgegebeneStimmen) {
        self.requirement = requirement
        self.basis = basis
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requirement = c.value(.requirement, .einfach)
        basis = c.value(.basis, .abgegebeneStimmen)
    }

    /// BGB § 32: simple majority of the votes cast.
    public static let bgbBeschluss = MajorityRule(requirement: .einfach, basis: .abgegebeneStimmen)
    /// BGB § 33: three quarters of the votes cast.
    public static let bgbSatzungsaenderung = MajorityRule(requirement: .dreiViertel, basis: .abgegebeneStimmen)
    /// BGB § 33 Abs. 1 S. 2: consent of all members.
    public static let bgbZweckaenderung = MajorityRule(requirement: .alleMitglieder, basis: .abgegebeneStimmen)
    /// BGB § 41: three quarters of the votes cast.
    public static let bgbAufloesung = MajorityRule(requirement: .dreiViertel, basis: .abgegebeneStimmen)

    /// "einfache Mehrheit der abgegebenen Stimmen", "drei Viertel der abgegebenen Stimmen".
    public var description: String {
        switch requirement {
        case .einfach: return "einfache Mehrheit \(basis.title)"
        case .alleMitglieder: return "Zustimmung aller Mitglieder, nicht erschienene schriftlich"
        default: return "\(requirement.phrase) \(basis.title)"
        }
    }
}

// MARK: - Satzung

public struct SatzungRules: Codable, Equatable, Sendable {
    public var quorum: QuorumRule
    /// Ordinary resolutions, elections and Entlastung.
    public var beschluss: MajorityRule
    public var satzungsaenderung: MajorityRule
    public var zweckaenderung: MajorityRule
    public var aufloesung: MajorityRule

    public init(quorum: QuorumRule = .keine, beschluss: MajorityRule = .bgbBeschluss,
                satzungsaenderung: MajorityRule = .bgbSatzungsaenderung,
                zweckaenderung: MajorityRule = .bgbZweckaenderung, aufloesung: MajorityRule = .bgbAufloesung) {
        self.quorum = quorum
        self.beschluss = beschluss
        self.satzungsaenderung = satzungsaenderung
        self.zweckaenderung = zweckaenderung
        self.aufloesung = aufloesung
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quorum = c.value(.quorum, .keine)
        beschluss = c.value(.beschluss, .bgbBeschluss)
        satzungsaenderung = c.value(.satzungsaenderung, .bgbSatzungsaenderung)
        zweckaenderung = c.value(.zweckaenderung, .bgbZweckaenderung)
        aufloesung = c.value(.aufloesung, .bgbAufloesung)
    }

    public func majority(for kind: ResolutionKind) -> MajorityRule {
        switch kind {
        case .satzungsaenderung: return satzungsaenderung
        case .zweckaenderung: return zweckaenderung
        case .aufloesung: return aufloesung
        case .einfach, .wahl, .entlastung: return beschluss
        }
    }
}

// MARK: - App settings

public struct AppSettings: Codable, Equatable, Sendable {
    public var vereinName: String
    public var protokollfuehrung: String
    public var versammlungsleitung: String
    /// Usual meeting place, prefilled in new meetings.
    public var ort: String
    /// Rules for member meetings (MV, JHV, außerordentliche MV).
    public var mitglieder: SatzungRules
    /// Quorum of the board; the board decides by the ordinary majority rule.
    public var vorstandQuorum: QuorumRule

    public init(vereinName: String = "", protokollfuehrung: String = "", versammlungsleitung: String = "",
                ort: String = "", mitglieder: SatzungRules = SatzungRules(),
                vorstandQuorum: QuorumRule = .nichtFestgelegt) {
        self.vereinName = vereinName
        self.protokollfuehrung = protokollfuehrung
        self.versammlungsleitung = versammlungsleitung
        self.ort = ort
        self.mitglieder = mitglieder
        self.vorstandQuorum = vorstandQuorum
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vereinName = c.value(.vereinName, "")
        protokollfuehrung = c.value(.protokollfuehrung, "")
        versammlungsleitung = c.value(.versammlungsleitung, "")
        ort = c.value(.ort, "")
        mitglieder = c.value(.mitglieder, SatzungRules())
        vorstandQuorum = c.value(.vorstandQuorum, .nichtFestgelegt)
    }

    /// Rules to copy into a new meeting of this kind.
    public func rules(for kind: MeetingKind) -> SatzungRules {
        guard kind.isBoardMeeting else { return mitglieder }
        var r = mitglieder
        r.quorum = vorstandQuorum
        return r
    }

    /// A new meeting with the club's defaults filled in.
    public func newMeeting(kind: MeetingKind, date: Date, now: Date = Date()) -> Meeting {
        Meeting(vereinName: vereinName, kind: kind, date: date, ort: ort, versammlungsleitung: versammlungsleitung,
                protokollfuehrung: protokollfuehrung, rules: rules(for: kind), createdAt: now)
    }
}

// MARK: - Agenda templates

/// The usual agenda for each kind of meeting, as a starting point the user edits.
public enum AgendaTemplate {
    public static func titles(for kind: MeetingKind) -> [String] {
        switch kind {
        case .jahreshauptversammlung:
            return ["Begrüßung und Feststellung der Beschlussfähigkeit", "Genehmigung des Protokolls der letzten Versammlung",
                    "Bericht des Vorstands", "Kassenbericht und Bericht der Kassenprüfer", "Entlastung des Vorstands",
                    "Wahlen", "Anträge", "Verschiedenes"]
        case .mitgliederversammlung:
            return ["Begrüßung und Feststellung der Beschlussfähigkeit", "Genehmigung des Protokolls der letzten Versammlung",
                    "Bericht des Vorstands", "Anträge", "Verschiedenes"]
        case .ausserordentlicheMitgliederversammlung:
            return ["Begrüßung und Feststellung der Beschlussfähigkeit", "Anlass der Versammlung", "Beschlussfassung",
                    "Verschiedenes"]
        case .vorstandssitzung:
            return ["Begrüßung und Feststellung der Beschlussfähigkeit", "Protokoll der letzten Sitzung", "Berichte",
                    "Verschiedenes"]
        }
    }

    public static func items(for kind: MeetingKind) -> [AgendaItem] {
        titles(for: kind).enumerated().map { AgendaItem(number: $0.offset + 1, title: $0.element) }
    }
}
