import Foundation

/// A resolution found in a transcript, for the user to confirm or correct. Never written into the protocol by itself.
public struct VoteProposal: Equatable, Sendable {
    public var votes: VoteTally
    /// What the chair announced, if heard.
    public var outcome: ResolutionOutcome?
    public var kind: ResolutionKind
    /// The sentence that most likely states the motion.
    public var antragHint: String?
    public var kandidat: String?
    public var wahlAngenommen: Bool?
    /// The sentences the votes were read from.
    public var evidence: String
    /// Things the user should check ("Gegenstimmen wurden nicht genannt.").
    public var notes: [String]

    /// The draft resolution for the review screen.
    public func draft() -> Resolution {
        var antrag = antragHint ?? ""
        if kind == .wahl, let kandidat, !kandidat.isEmpty, antrag.isEmpty { antrag = "Wahl von \(kandidat)" }
        return Resolution(antragstext: antrag, kind: kind, kandidat: kandidat ?? "", wahlAngenommen: wahlAngenommen,
                          votes: votes, result: outcome, evidence: evidence)
    }
}

/// Finds vote results in spoken German: "einstimmig angenommen", "bei zwei Enthaltungen angenommen",
/// "mit 12 Ja-Stimmen, 3 Nein-Stimmen und einer Enthaltung", "17 dafür, 2 dagegen", and the question-and-answer form
/// "Wer ist dagegen? Zwei."
public enum VoteExtractor {
    static let n = GermanNumbers.pattern

    // Counts with the number in front.
    static let yesBefore = Rx.make("\\b(\(n))\\s+(?:ja-?\\s?stimmen|ja-?\\s?stimme|stimmen\\s+dafür|stimme\\s+dafür|dafür|ja\\b|zustimmungen|stimmen\\s+für\\s+den\\s+antrag)")
    static let noBefore = Rx.make("\\b(\(n))\\s+(?:nein-?\\s?stimmen|nein-?\\s?stimme|gegenstimmen|gegenstimme|stimmen\\s+dagegen|stimme\\s+dagegen|dagegen|nein\\b)")
    static let abstainBefore = Rx.make("\\b(\(n))\\s+(?:stimm)?enthaltung(?:en)?\\b|\\b(\(n))\\s+(?:mitglieder\\s+|personen\\s+)?(?:enthalten|enthält)\\s+sich|\\b(\(n))\\s+(?:hat|haben)\\s+sich\\s+enthalten")
    // Counts with the number after ("Ja-Stimmen: 17", "dagegen 2").
    static let yesAfter = Rx.make("(?:ja-?\\s?stimmen|dafür|zustimmungen)\\s*[:=]?\\s*\\b(\(n))\\b(?!\\s+(?:nein|dagegen|gegen|enthalt))")
    static let noAfter = Rx.make("(?:nein-?\\s?stimmen|gegenstimmen|dagegen)\\s*[:=]?\\s*\\b(\(n))\\b(?!\\s+(?:ja|dafür|enthalt))")
    static let abstainAfter = Rx.make("(?:stimm)?enthaltungen\\s*[:=]?\\s*\\b(\(n))\\b")
    static let noneAgainst = Rx.make("\\b(?:ohne|keine)\\s+(?:gegenstimmen?|nein-?\\s?stimmen?)")
    static let noneAbstain = Rx.make("\\b(?:ohne|keine)\\s+(?:stimm)?enthaltung(?:en)?")
    static let withVotes = Rx.make("\\bmit\\s+(\(n))\\s+stimmen\\b(?!\\s+(?:dagegen|gegen))")

    static let unanimous = Rx.make("\\beinstimmig")
    static let rejected = Rx.make("\\babgelehnt|\\bnicht\\s+(?:angenommen|beschlossen|gewählt|entlastet)|\\bkeine\\s+mehrheit|\\bdurchgefallen|\\bverweigert")
    static let accepted = Rx.make("\\bangenommen|\\bbeschlossen|\\bgewählt|\\bentlastet|\\bzugestimmt")
    static let wahlAnnahme = Rx.make("\\b(?:nehme|nimmt)\\s+(?:die|seine|ihre)\\s+wahl\\s+(?:gerne\\s+|gern\\s+)?an\\b|\\bwahl\\s+wird\\s+angenommen")
    static let wahlAblehnung = Rx.make("\\b(?:nehme|nimmt)\\s+(?:die|seine|ihre)\\s+wahl\\s+nicht\\s+an\\b|\\blehnt\\s+die\\s+wahl\\s+ab")

    // Questions the chair asks, answered in the next sentence ("Wer ist dagegen? Zwei.").
    static let askYes = Rx.make("\\bwer\\s+(?:ist|stimmt)\\s+(?:dafür|für|zu)|\\bja-?\\s?stimmen\\s*\\?|\\bwer\\s+(?:möchte|will)\\s+zustimmen")
    static let askNo = Rx.make("\\bwer\\s+(?:ist|stimmt)\\s+dagegen|\\bgegenstimmen\\s*\\?|\\bnein-?\\s?stimmen\\s*\\?")
    static let askAbstain = Rx.make("\\bwer\\s+enthält\\s+sich|\\benthaltungen\\s*\\?")
    static let answerNumber = Rx.make("^\\W*(\(n))\\b")
    static let answerNone = Rx.make("^\\W*(?:keine|keiner|niemand|null)\\b")

    // Where the motion is stated.
    static let strongAntrag = Rx.make("\\bbeantrag|\\bstellt\\s+den\\s+antrag|\\bantrag\\s+(?:auf|lautet|des|der|von)|\\bschlägt\\s+vor|\\bvorgeschlagen|\\bzur\\s+abstimmung\\s+steht|\\bsoll(?:en)?\\b.*\\bwerden\\b")
    static let weakAntrag = Rx.make("\\bantrag|\\babstimm|\\bstimmen\\s+(?:jetzt\\s+)?(?:über|ab)|\\bwahl\\b|\\bentlastung")

    /// Passive with the motion as subject: "Der Antrag ist angenommen", "Der Vorschlag wurde abgelehnt".
    static let motionSubject = Rx.make("\\b(?:antrag|vorschlag|beschlussvorschlag|beschlussvorlage|wahlvorschlag|satzungsänderung|änderung|auflösung)\\b[^.?!]*\\b(?:ist|wurde|wird|sind|wurden|gilt\\s+als)\\b[^.?!]*\\b(?:angenommen|abgelehnt|beschlossen)")

    static let person = Rx.make("\\b(?:Frau|Herrn?)\\s+(\\p{Lu}[\\p{L}\\-]+(?:\\s+\\p{Lu}[\\p{L}\\-]+)?)", caseInsensitive: false)

    struct Counts {
        var yes: Int?
        var no: Int?
        var abstain: Int?
        var any: Bool { yes != nil || no != nil || abstain != nil }
        var count: Int { [yes, no, abstain].compactMap { $0 }.count }

        mutating func merge(_ o: Counts) {
            if yes == nil { yes = o.yes }
            if no == nil { no = o.no }
            if abstain == nil { abstain = o.abstain }
        }
    }

    static func number(_ m: NSTextCheckingResult, in s: String) -> Int? {
        for i in 1..<m.numberOfRanges {
            if let g = Rx.group(m, i, in: s), let v = GermanNumbers.value(of: g) { return v }
        }
        return nil
    }

    static func firstNumber(_ rx: NSRegularExpression, in s: String) -> Int? {
        for m in Rx.matches(rx, in: s) { if let v = number(m, in: s) { return v } }
        return nil
    }

    /// Counts stated in one sentence.
    static func sentenceCounts(in s: String) -> Counts {
        var c = Counts()
        c.yes = firstNumber(yesBefore, in: s)
        c.no = firstNumber(noBefore, in: s)
        c.abstain = firstNumber(abstainBefore, in: s)
        if c.yes == nil { c.yes = firstNumber(yesAfter, in: s) }
        if c.no == nil { c.no = firstNumber(noAfter, in: s) }
        if c.abstain == nil { c.abstain = firstNumber(abstainAfter, in: s) }
        if c.no == nil, Rx.contains(noneAgainst, s) { c.no = 0 }
        if c.abstain == nil, Rx.contains(noneAbstain, s) { c.abstain = 0 }
        if c.yes == nil, let v = firstNumber(withVotes, in: s) { c.yes = v }
        return c
    }

    static func outcome(in s: String) -> ResolutionOutcome? {
        if Rx.contains(rejected, s) { return .abgelehnt }
        if Rx.contains(accepted, s) { return .angenommen }
        return nil
    }

    enum Asked { case yes, no, abstain }

    static func question(in s: String) -> Asked? {
        guard s.contains("?") || s.lowercased().hasPrefix("wer ") else { return nil }
        if Rx.contains(askNo, s) { return .no }
        if Rx.contains(askAbstain, s) { return .abstain }
        if Rx.contains(askYes, s) { return .yes }
        return nil
    }

    static func answer(in s: String) -> Int? {
        if Rx.contains(answerNone, s) { return 0 }
        if let m = Rx.first(answerNumber, in: s), let v = number(m, in: s) {
            // "Ein Antrag liegt vor" is not an answer: the number must stand (almost) alone.
            let words = s.split(whereSeparator: { $0.isWhitespace }).count
            return words <= 4 ? v : nil
        }
        return nil
    }

    /// All vote results in the text, in order.
    public static func extract(from text: String) -> [VoteProposal] {
        let sentences = SentenceSplitter.split(text)
        var proposals: [VoteProposal] = []
        var blockStart: Int? = nil
        var counts = Counts()
        var isUnanimous = false
        var pending: Asked? = nil
        var asked_ = false
        var lastClosed = -1

        func reset() {
            asked_ = false
            blockStart = nil
            counts = Counts()
            isUnanimous = false
            pending = nil
        }

        for (i, s) in sentences.enumerated() {
            var cue = false
            if let asked = pending, let v = answer(in: s) {
                switch asked {
                case .yes: if counts.yes == nil { counts.yes = v }
                case .no: if counts.no == nil { counts.no = v }
                case .abstain: if counts.abstain == nil { counts.abstain = v }
                }
                cue = true
            }
            pending = nil
            if let asked = question(in: s) {
                pending = asked
                asked_ = true
                cue = true
            }
            let c = sentenceCounts(in: s)
            if c.any { counts.merge(c); cue = true }
            if Rx.contains(unanimous, s) { isUnanimous = true; cue = true }
            // "Ich nehme die Wahl an" belongs to the result before it; it is not a new vote.
            let isAcceptance = Rx.contains(wahlAnnahme, s) || Rx.contains(wahlAblehnung, s)
            // An outcome word only counts in vote talk ("Wer ist dafür? … angenommen") or with the motion as
            // subject ("Der Antrag ist abgelehnt"). "Die Gemeinde hat unseren Förderantrag abgelehnt" is no vote.
            let voteTalk = counts.any || isUnanimous || asked_
            let candidateResult = isAcceptance ? nil : outcome(in: s)
            let result = candidateResult.flatMap { voteTalk || Rx.contains(motionSubject, s) ? $0 : nil }
            if result != nil { cue = true }

            if cue && blockStart == nil { blockStart = i }

            if let result {
                // Close the block with the announced result.
                let start = blockStart ?? i
                proposals.append(makeProposal(sentences: sentences, from: start, to: i, counts: counts,
                                              unanimous: isUnanimous, outcome: result, searchFrom: lastClosed + 1))
                lastClosed = i
                reset()
            } else if !cue && pending == nil, let start = blockStart {
                // The vote talk ended without an announced result.
                if isUnanimous || counts.count >= 2 {
                    proposals.append(makeProposal(sentences: sentences, from: start, to: i - 1, counts: counts,
                                                  unanimous: isUnanimous, outcome: nil, searchFrom: lastClosed + 1))
                    lastClosed = i - 1
                }
                reset()
            }
        }
        if let start = blockStart, isUnanimous || counts.count >= 2 {
            proposals.append(makeProposal(sentences: sentences, from: start, to: sentences.count - 1, counts: counts,
                                          unanimous: isUnanimous, outcome: nil, searchFrom: lastClosed + 1))
        }
        return proposals
    }

    static func makeProposal(sentences: [String], from start: Int, to end: Int, counts: Counts, unanimous: Bool,
                             outcome: ResolutionOutcome?, searchFrom: Int) -> VoteProposal {
        let block = Array(sentences[start...max(start, end)])
        let evidence = block.joined(separator: " ")
        var notes: [String] = []
        var votes: VoteTally
        if unanimous && outcome == .abgelehnt {
            // "einstimmig abgelehnt": nobody voted for it.
            votes = .einstimmigAbgelehnt(abstain: counts.abstain ?? 0)
            if let n = counts.no { votes.no = n }
        } else if unanimous {
            votes = .einstimmig(abstain: counts.abstain ?? 0)
            if let y = counts.yes { votes.yes = y }
        } else if counts.yes != nil || counts.no != nil {
            votes = VoteTally(mode: .gezaehlt, yes: counts.yes, no: counts.no, abstain: counts.abstain ?? 0)
            if counts.yes == nil { notes.append("Die Zahl der Ja-Stimmen wurde nicht genannt.") }
            if counts.no == nil { notes.append("Die Zahl der Nein-Stimmen wurde nicht genannt.") }
        } else if let a = counts.abstain, outcome == .angenommen {
            // "bei zwei Enthaltungen angenommen": usually means without votes against, but it was not said.
            votes = .einstimmig(abstain: a)
            notes.append("Gegenstimmen wurden nicht genannt. Bitte prüfen, ob es wirklich keine gab.")
        } else if let a = counts.abstain {
            votes = VoteTally(mode: .gezaehlt, yes: nil, no: nil, abstain: a)
            notes.append("Nur die Enthaltungen wurden genannt.")
        } else {
            votes = .offen
            notes.append("Im Mitschnitt ist kein Stimmenergebnis zu erkennen.")
        }
        if outcome == nil { notes.append("Das Ergebnis wurde nicht ausdrücklich verkündet.") }

        // Motion: the most recent strong cue before the block, else a weak one, within the last eight sentences.
        let lower = max(searchFrom, start - 8)
        var hint: String? = nil
        var context = ""
        if lower < start {
            let window = Array(sentences[lower..<start])
            context = window.joined(separator: " ")
            if let s = window.last(where: { Rx.contains(strongAntrag, $0) && !isProcedural($0) }) { hint = s }
            else if let s = window.last(where: { Rx.contains(weakAntrag, $0) && !isProcedural($0) }) { hint = s }
        }
        if hint == nil, let s = block.first(where: { Rx.contains(strongAntrag, $0) }) { hint = s }

        let all = (context + " " + evidence).lowercased()
        var kind: ResolutionKind = .einfach
        if all.contains("satzung") { kind = .satzungsaenderung }
        if all.contains("zweck") && (all.contains("änder") || all.contains("satzung")) { kind = .zweckaenderung }
        if all.contains("auflösung") || all.contains("aufzulösen") || all.contains("aufgelöst") { kind = .aufloesung }
        if all.contains("entlast") { kind = .entlastung }
        if Rx.contains(Rx.make("\\bgewählt|\\bwahl\\b|\\bwählen"), evidence) || (kind == .einfach && all.contains("zur wahl")) {
            if !all.contains("entlast") { kind = .wahl }
        }

        var kandidat: String? = nil
        var annahme: Bool? = nil
        if kind == .wahl {
            kandidat = candidate(before: evidence, context: context)
            // Acceptance is often said right after the result.
            let after = sentences[min(sentences.count, end + 1)..<min(sentences.count, end + 4)].joined(separator: " ")
            let scope = evidence + " " + after
            if Rx.contains(wahlAblehnung, scope) { annahme = false } else if Rx.contains(wahlAnnahme, scope) { annahme = true }
            if annahme == nil { notes.append("Ob die Wahl angenommen wurde, ist nicht zu hören.") }
        }
        return VoteProposal(votes: votes, outcome: outcome, kind: kind, antragHint: hint.map(clean), kandidat: kandidat,
                            wahlAngenommen: annahme, evidence: evidence, notes: notes)
    }

    /// "Wir stimmen jetzt ab." says nothing about the motion.
    static func isProcedural(_ s: String) -> Bool {
        let words = s.split(whereSeparator: { $0.isWhitespace }).count
        return words <= 6 && Rx.contains(Rx.make("\\bstimmen\\b.*\\bab\\b|\\babstimmung\\b"), s) && !Rx.contains(Rx.make("\\bbeantrag"), s)
    }

    /// The person nearest to the result; a longer mention with the same surname wins ("Frau Sabine Wendt").
    static func candidate(before evidence: String, context: String) -> String? {
        let text = context + " " + evidence
        let names = Rx.matches(person, in: text).compactMap { Rx.group($0, 1, in: text) }
        guard let nearestInEvidence = Rx.matches(person, in: evidence).compactMap({ Rx.group($0, 1, in: evidence) }).first
                ?? names.last else { return nil }
        let surname = nearestInEvidence.split(separator: " ").last.map(String.init) ?? nearestInEvidence
        let longer = names.filter { $0.hasSuffix(surname) }.max { $0.count < $1.count }
        return longer ?? nearestInEvidence
    }

    static func clean(_ s: String) -> String {
        var t = Filler.strip(s)
        if let first = t.first, first.isLowercase { t = first.uppercased() + t.dropFirst() }
        return t
    }
}
