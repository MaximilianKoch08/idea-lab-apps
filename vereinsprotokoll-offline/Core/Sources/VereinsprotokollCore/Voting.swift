import Foundation

public enum VoteDecision: String, Equatable, Sendable {
    case angenommen
    case abgelehnt
    /// Votes missing or incomplete.
    case unklar

    public var outcome: ResolutionOutcome? {
        switch self {
        case .angenommen: return .angenommen
        case .abgelehnt: return .abgelehnt
        case .unklar: return nil
        }
    }
}

public struct VoteEvaluation: Equatable, Sendable {
    public var decision: VoteDecision
    /// "erforderlich: mehr Ja- als Nein-Stimmen", "erforderlich: drei Viertel der abgegebenen Stimmen (mindestens 15 von 20)".
    public var requirement: String
    /// Why it came out this way, in one sentence.
    public var reason: String
    /// Inconsistencies worth a look before signing.
    public var issues: [String]
}

/// Majority rules for German clubs.
///
/// - BGB § 32 Abs. 1 S. 3: the majority of the votes cast decides; the BGH (II ZR 154/81) does not count abstentions.
/// - BGB § 33 Abs. 1 S. 1: a change to the Satzung needs three quarters of the votes cast.
/// - Both can be changed by the Satzung (BGB § 40), which is why the rule comes from the meeting's settings.
/// A tie is no majority, so the motion fails.
public enum VoteEvaluator {
    public static func evaluate(_ r: Resolution, in meeting: Meeting) -> VoteEvaluation {
        evaluate(r.votes, rule: meeting.rules.majority(for: r.kind), present: meeting.anwesend)
    }

    public static func evaluate(_ votes: VoteTally, rule: MajorityRule, present: Int?) -> VoteEvaluation {
        var issues: [String] = []
        let requirement = requirementText(rule, votes: votes, present: present)

        for (label, value) in [("Ja", votes.yes), ("Nein", votes.no), ("Enthaltungen", votes.abstain)] {
            if let value, value < 0 { issues.append("Negative Zahl bei \(label).") }
        }
        if let total = votes.totalCast, let present, total > present {
            issues.append("Es sind \(total) Stimmen eingetragen, aber nur \(present) Stimmberechtigte anwesend.")
        }
        if votes.mode == .einstimmig, let abstain = votes.abstain, let present, abstain >= present, present > 0 {
            issues.append("Alle Anwesenden haben sich enthalten – dann ist der Antrag nicht einstimmig angenommen.")
        }

        switch votes.mode {
        case .offen:
            return VoteEvaluation(decision: .unklar, requirement: requirement,
                                  reason: "Das Abstimmungsergebnis ist nicht eingetragen.", issues: issues)
        case .einstimmig:
            if rule.basis == .anwesendeStimmberechtigte, let abstain = votes.abstain, abstain > 0 {
                // Abstentions count like no when the basis is everyone present.
                guard let present else {
                    return VoteEvaluation(decision: .unklar, requirement: requirement,
                                          reason: "Für diese Mehrheit fehlt die Zahl der Anwesenden.", issues: issues)
                }
                let yes = votes.yes ?? max(0, present - abstain)
                let passed = passes(yes: yes, base: present, requirement: rule.requirement)
                return VoteEvaluation(decision: passed ? .angenommen : .abgelehnt, requirement: requirement,
                                      reason: passed ? "Ohne Gegenstimmen und mit genug Ja-Stimmen der Anwesenden."
                                          : "Wegen der Enthaltungen fehlen Ja-Stimmen der Anwesenden.",
                                      issues: issues)
            }
            if let yes = votes.yes, yes == 0 {
                return VoteEvaluation(decision: .abgelehnt, requirement: requirement,
                                      reason: "Es gab keine Ja-Stimme.", issues: issues)
            }
            return VoteEvaluation(decision: .angenommen, requirement: requirement,
                                  reason: "Es gab keine Gegenstimme.", issues: issues)
        case .gezaehlt:
            guard let yes = votes.yes, let no = votes.no else {
                return VoteEvaluation(decision: .unklar, requirement: requirement,
                                      reason: "Ja- oder Nein-Stimmen fehlen.", issues: issues)
            }
            let base: Int
            switch rule.basis {
            case .abgegebeneStimmen:
                base = yes + no
            case .anwesendeStimmberechtigte:
                guard let present else {
                    return VoteEvaluation(decision: .unklar, requirement: requirement,
                                          reason: "Für diese Mehrheit fehlt die Zahl der Anwesenden.", issues: issues)
                }
                base = present
            }
            if base == 0 {
                return VoteEvaluation(decision: .abgelehnt, requirement: requirement,
                                      reason: "Es wurde keine Ja- oder Nein-Stimme abgegeben.", issues: issues)
            }
            if rule.requirement == .einfach && rule.basis == .abgegebeneStimmen && yes == no {
                return VoteEvaluation(decision: .abgelehnt, requirement: requirement,
                                      reason: "Stimmengleichheit: Der Antrag hat keine Mehrheit.", issues: issues)
            }
            let passed = passes(yes: yes, base: base, requirement: rule.requirement)
            let reason: String
            if passed {
                reason = "\(yes) Ja-Stimmen reichen (\(requirementShort(rule.requirement, base: base)))."
            } else {
                reason = "\(yes) Ja-Stimmen reichen nicht (\(requirementShort(rule.requirement, base: base)))."
            }
            return VoteEvaluation(decision: passed ? .angenommen : .abgelehnt, requirement: requirement,
                                  reason: reason, issues: issues)
        }
    }

    /// Smallest number of yes votes that passes, given the base.
    public static func minimumYes(base: Int, requirement: MajorityRequirement) -> Int {
        guard base > 0 else { return 1 }
        if let f = requirement.fraction {
            return (base * f.numerator + f.denominator - 1) / f.denominator
        }
        return base / 2 + 1
    }

    static func passes(yes: Int, base: Int, requirement: MajorityRequirement) -> Bool {
        guard base > 0 else { return false }
        if let f = requirement.fraction { return yes * f.denominator >= f.numerator * base }
        return yes * 2 > base
    }

    static func requirementShort(_ requirement: MajorityRequirement, base: Int) -> String {
        "mindestens \(minimumYes(base: base, requirement: requirement)) von \(base)"
    }

    static func requirementText(_ rule: MajorityRule, votes: VoteTally, present: Int?) -> String {
        var s: String
        switch (rule.requirement, rule.basis) {
        case (.einfach, .abgegebeneStimmen): s = "erforderlich: mehr Ja- als Nein-Stimmen"
        case (.einfach, .anwesendeStimmberechtigte): s = "erforderlich: mehr als die Hälfte der anwesenden Stimmberechtigten"
        default: s = "erforderlich: \(rule.requirement.phrase) \(rule.basis.title)"
        }
        if rule.requirement != .einfach || rule.basis == .anwesendeStimmberechtigte {
            var base: Int?
            switch rule.basis {
            case .abgegebeneStimmen:
                if votes.mode == .gezaehlt, let y = votes.yes, let n = votes.no { base = y + n }
            case .anwesendeStimmberechtigte: base = present
            }
            if let base, base > 0 { s += " (\(requirementShort(rule.requirement, base: base)))" }
        }
        return s
    }
}

// MARK: - Vote lines for the protocol

public enum VoteText {
    /// "18 Ja, 2 Nein, 1 Enthaltung", "einstimmig", "einstimmig bei 2 Enthaltungen", nil when not recorded.
    public static func tally(_ v: VoteTally) -> String? {
        switch v.mode {
        case .offen: return nil
        case .einstimmig:
            let a = v.abstain ?? 0
            var s = "einstimmig"
            if let yes = v.yes { s += " (\(yes) Ja)" }
            if a > 0 { s += " bei \(enthaltungen(a))" }
            return s
        case .gezaehlt:
            let yes = v.yes.map(String.init) ?? "?"
            let no = v.no.map(String.init) ?? "?"
            return "\(yes) Ja, \(no) Nein, \(enthaltungen(v.abstain ?? 0))"
        }
    }

    /// "1 Enthaltung", "2 Enthaltungen", "0 Enthaltungen".
    public static func enthaltungen(_ n: Int) -> String { n == 1 ? "1 Enthaltung" : "\(n) Enthaltungen" }

    /// The word for the result, by kind: "angenommen", "gewählt", "abgelehnt", "nicht gewählt".
    public static func outcomeWord(_ o: ResolutionOutcome, kind: ResolutionKind) -> String {
        switch (kind, o) {
        case (.wahl, .angenommen): return "gewählt"
        case (.wahl, .abgelehnt): return "nicht gewählt"
        case (.entlastung, .angenommen): return "angenommen, Entlastung erteilt"
        case (.entlastung, .abgelehnt): return "abgelehnt, Entlastung verweigert"
        case (_, .angenommen): return "angenommen"
        case (_, .abgelehnt): return "abgelehnt"
        }
    }

    /// "Abstimmung: 18 Ja, 2 Nein, 1 Enthaltung – angenommen". Uses the announced result, else the evaluated one.
    public static func line(_ r: Resolution, in meeting: Meeting) -> String {
        let label = r.kind == .wahl ? "Wahl" : "Abstimmung"
        guard let tally = tally(r.votes) else { return "\(label): Ergebnis nicht erfasst" }
        let outcome = r.result ?? VoteEvaluator.evaluate(r, in: meeting).decision.outcome
        guard let outcome else { return "\(label): \(tally)" }
        if r.votes.mode == .einstimmig {
            return "\(label): \(tally) \(outcomeWord(outcome, kind: r.kind))"
        }
        return "\(label): \(tally) – \(outcomeWord(outcome, kind: r.kind))"
    }
}
