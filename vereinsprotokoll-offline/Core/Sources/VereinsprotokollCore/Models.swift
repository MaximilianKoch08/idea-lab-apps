import Foundation

// MARK: - Meeting kind

public enum MeetingKind: String, Codable, CaseIterable, Sendable {
    case mitgliederversammlung
    case jahreshauptversammlung
    case ausserordentlicheMitgliederversammlung
    case vorstandssitzung

    public var title: String {
        switch self {
        case .mitgliederversammlung: return "Mitgliederversammlung"
        case .jahreshauptversammlung: return "Jahreshauptversammlung"
        case .ausserordentlicheMitgliederversammlung: return "Außerordentliche Mitgliederversammlung"
        case .vorstandssitzung: return "Vorstandssitzung"
        }
    }

    /// "Protokoll der Jahreshauptversammlung", "Protokoll der außerordentlichen Mitgliederversammlung".
    public var protocolTitle: String {
        switch self {
        case .ausserordentlicheMitgliederversammlung: return "Protokoll der außerordentlichen Mitgliederversammlung"
        default: return "Protokoll der \(title)"
        }
    }

    public var isBoardMeeting: Bool { self == .vorstandssitzung }

    /// Who chairs: "Versammlungsleitung" for member meetings, "Sitzungsleitung" for the board.
    public var leitungLabel: String { isBoardMeeting ? "Sitzungsleitung" : "Versammlungsleitung" }

    /// Subject of the quorum sentence.
    public var bodyNoun: String { isBoardMeeting ? "Der Vorstand" : "Die Versammlung" }

    /// "stimmberechtigten Mitgliedern" / "Vorstandsmitgliedern" (dative plural, after "von").
    public var membersDative: String { isBoardMeeting ? "Vorstandsmitgliedern" : "stimmberechtigten Mitgliedern" }

    /// Label for the member count field.
    public var membersLabel: String { isBoardMeeting ? "Vorstandsmitglieder" : "Stimmberechtigte Mitglieder" }

    /// "Ende der Versammlung" / "Ende der Sitzung".
    public var endLabel: String { isBoardMeeting ? "Ende der Sitzung" : "Ende der Versammlung" }
}

// MARK: - Clock time

/// A time of day without a date ("19:00 Uhr"). Kept apart from `Date` so time zones never shift it.
public struct ClockTime: Codable, Hashable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        let total = ((hour * 60 + minute) % 1440 + 1440) % 1440
        self.hour = total / 60
        self.minute = total % 60
    }

    public var minutesSinceMidnight: Int { hour * 60 + minute }

    /// "19:00"
    public var short: String { String(format: "%02d:%02d", hour, minute) }

    /// "19:00 Uhr"
    public var text: String { short + " Uhr" }

    public func adding(minutes: Int) -> ClockTime { ClockTime(hour: hour, minute: minute + minutes) }

    /// Reads "19:30", "19.30", "1930", "19 Uhr", "19:30 Uhr". Nil for anything else.
    public static func parse(_ text: String) -> ClockTime? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasSuffix("uhr") { s = String(s.dropLast(3)).trimmingCharacters(in: .whitespaces) }
        let parts = s.split(whereSeparator: { $0 == ":" || $0 == "." }).map(String.init)
        var h: Int?
        var m: Int?
        if parts.count == 2 {
            h = Int(parts[0]); m = Int(parts[1])
        } else if parts.count == 1, let v = Int(parts[0]) {
            if parts[0].count <= 2 { h = v; m = 0 } else if parts[0].count == 4 { h = v / 100; m = v % 100 }
        }
        guard let h, let m, (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return ClockTime(hour: h, minute: m)
    }

    public static func < (a: ClockTime, b: ClockTime) -> Bool { a.minutesSinceMidnight < b.minutesSinceMidnight }
}

// MARK: - Invitation

public struct Invitation: Codable, Equatable, Sendable {
    /// When the invitation went out.
    public var date: Date?
    /// Form- und fristgerecht laut Satzung? Nil = not stated yet.
    public var ordnungsgemaess: Bool?

    public init(date: Date? = nil, ordnungsgemaess: Bool? = nil) {
        self.date = date
        self.ordnungsgemaess = ordnungsgemaess
    }
}

// MARK: - Votes

public enum VoteMode: String, Codable, CaseIterable, Sendable {
    /// Not recorded yet.
    case offen
    /// Yes / no / abstentions counted.
    case gezaehlt
    /// No votes against ("einstimmig angenommen"); abstentions may still be given.
    case einstimmig
    /// No votes in favour ("einstimmig abgelehnt"); abstentions may still be given.
    case einstimmigAbgelehnt
}

public struct VoteTally: Codable, Equatable, Sendable {
    public var mode: VoteMode
    public var yes: Int?
    public var no: Int?
    public var abstain: Int?

    public init(mode: VoteMode = .offen, yes: Int? = nil, no: Int? = nil, abstain: Int? = nil) {
        self.mode = mode
        self.yes = yes
        self.no = no
        self.abstain = abstain
    }

    public static let offen = VoteTally()

    public static func counted(_ yes: Int, _ no: Int, _ abstain: Int = 0) -> VoteTally {
        VoteTally(mode: .gezaehlt, yes: yes, no: no, abstain: abstain)
    }

    public static func einstimmig(abstain: Int = 0) -> VoteTally {
        VoteTally(mode: .einstimmig, yes: nil, no: 0, abstain: abstain)
    }

    public static func einstimmigAbgelehnt(abstain: Int = 0) -> VoteTally {
        VoteTally(mode: .einstimmigAbgelehnt, yes: 0, no: nil, abstain: abstain)
    }

    /// True when the count is complete enough to decide (counted with yes and no, or unanimous).
    public var isComplete: Bool {
        switch mode {
        case .offen: return false
        case .einstimmig, .einstimmigAbgelehnt: return true
        case .gezaehlt: return yes != nil && no != nil
        }
    }

    /// Votes that were cast in total (yes + no + abstentions) when known.
    public var totalCast: Int? {
        switch mode {
        case .offen: return nil
        case .einstimmig: return yes.map { $0 + (abstain ?? 0) }
        case .einstimmigAbgelehnt: return no.map { $0 + (abstain ?? 0) }
        case .gezaehlt:
            guard let yes, let no else { return nil }
            return yes + no + (abstain ?? 0)
        }
    }
}

// MARK: - Resolution

public enum ResolutionKind: String, Codable, CaseIterable, Sendable {
    case einfach
    case satzungsaenderung
    case wahl
    case entlastung
    /// Change of the club's purpose: BGB § 33 Abs. 1 S. 2 asks for the consent of all members.
    case zweckaenderung
    /// Dissolution of the club: BGB § 41, three quarters of the votes cast.
    case aufloesung

    public var title: String {
        switch self {
        case .einfach: return "Beschluss"
        case .satzungsaenderung: return "Satzungsänderung"
        case .wahl: return "Wahl"
        case .entlastung: return "Entlastung"
        case .zweckaenderung: return "Zweckänderung"
        case .aufloesung: return "Auflösung des Vereins"
        }
    }

    /// Kinds whose required majority is printed in the protocol.
    public var printsRequirement: Bool { self == .satzungsaenderung || self == .zweckaenderung || self == .aufloesung }
}

public enum ResolutionOutcome: String, Codable, CaseIterable, Sendable {
    case angenommen
    case abgelehnt
}

public struct Resolution: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    /// The motion as put to the vote ("Die Wasserumlage wird ab 2026 auf 24 € je Parzelle und Jahr erhöht.").
    public var antragstext: String
    public var kind: ResolutionKind
    /// Only for `.wahl`: the person standing.
    public var kandidat: String
    /// Only for `.wahl`: did the person accept? Nil = not recorded.
    public var wahlAngenommen: Bool?
    public var votes: VoteTally
    /// The result the chair announced. Nil = take the evaluated result.
    public var result: ResolutionOutcome?
    /// For drafts from the recording: the words that were heard.
    public var evidence: String

    public init(id: UUID = UUID(), antragstext: String = "", kind: ResolutionKind = .einfach, kandidat: String = "",
                wahlAngenommen: Bool? = nil, votes: VoteTally = .offen, result: ResolutionOutcome? = nil,
                evidence: String = "") {
        self.id = id
        self.antragstext = antragstext
        self.kind = kind
        self.kandidat = kandidat
        self.wahlAngenommen = wahlAngenommen
        self.votes = votes
        self.result = result
        self.evidence = evidence
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        antragstext = c.value(.antragstext, "")
        kind = c.value(.kind, .einfach)
        kandidat = c.value(.kandidat, "")
        wahlAngenommen = c.optional(.wahlAngenommen)
        votes = c.value(.votes, .offen)
        result = c.optional(.result)
        evidence = c.value(.evidence, "")
    }
}

// MARK: - Agenda item

public enum SummarySource: String, Codable, Sendable {
    /// Typed or edited by the user.
    case manuell
    /// Written by Apple's on-device language model.
    case geraetemodell
    /// The most informative sentences of the transcript (no AI).
    case auszug

    public var label: String {
        switch self {
        case .manuell: return "Von Hand geschrieben"
        case .geraetemodell: return "Entwurf von Apple Intelligence auf diesem Gerät"
        case .auszug: return "Entwurf aus den wichtigsten Sätzen der Abschrift"
        }
    }
}

public struct AgendaItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var number: Int
    public var title: String
    /// What was discussed, in protocol style.
    public var notes: String
    public var summarySource: SummarySource?
    /// The part of the transcript that belongs to this TOP.
    public var transcriptExcerpt: String
    /// Confirmed resolutions; only these appear in the protocol.
    public var resolutions: [Resolution]
    /// Proposals found in the recording; shown for confirmation, never printed.
    public var drafts: [Resolution]

    public init(id: UUID = UUID(), number: Int, title: String, notes: String = "", summarySource: SummarySource? = nil,
                transcriptExcerpt: String = "", resolutions: [Resolution] = [], drafts: [Resolution] = []) {
        self.id = id
        self.number = number
        self.title = title
        self.notes = notes
        self.summarySource = summarySource
        self.transcriptExcerpt = transcriptExcerpt
        self.resolutions = resolutions
        self.drafts = drafts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        number = c.value(.number, 0)
        title = c.value(.title, "")
        notes = c.value(.notes, "")
        summarySource = c.optional(.summarySource)
        transcriptExcerpt = c.value(.transcriptExcerpt, "")
        resolutions = c.value(.resolutions, [])
        drafts = c.value(.drafts, [])
    }

    /// "TOP 3"
    public var label: String { "TOP \(number)" }
}

// MARK: - Recording and transcript

/// A stretch of recognised speech. `start` is seconds into the recording.
public struct TranscriptSegment: Codable, Equatable, Sendable {
    public var start: Double
    public var duration: Double
    public var text: String

    public init(start: Double, duration: Double = 0, text: String) {
        self.start = start
        self.duration = duration
        self.text = text
    }

    public var midpoint: Double { start + max(0, duration) / 2 }
}

/// "From here on we are at this TOP": set when the user taps "Nächster TOP".
public struct AgendaMarker: Codable, Equatable, Sendable {
    public var itemID: UUID
    public var seconds: Double

    public init(itemID: UUID, seconds: Double) {
        self.itemID = itemID
        self.seconds = seconds
    }
}

/// The recording stopped for a while (phone call, alarm): `atSeconds` is the position in the file, `pausedSeconds`
/// how long it was interrupted in real time (nil if unknown).
public struct RecordingGap: Codable, Equatable, Sendable {
    public var atSeconds: Double
    public var pausedSeconds: Double?

    public init(atSeconds: Double, pausedSeconds: Double?) {
        self.atSeconds = atSeconds
        self.pausedSeconds = pausedSeconds
    }
}

/// A stretch of the recording in seconds.
public struct AudioSpan: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var length: Double { end - start }

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

public struct RecordingInfo: Codable, Equatable, Sendable {
    /// File name inside the app's recordings folder.
    public var fileName: String
    public var startedAt: Date
    /// Nil while recording or when the app was closed during the recording (until it is recovered).
    public var duration: Double?
    public var markers: [AgendaMarker]
    /// The app was closed during the recording; the file was recovered at the next launch.
    public var recovered: Bool
    public var gaps: [RecordingGap]
    /// The audio was deleted after the protocol was finished; markers and transcript stay.
    public var audioDeleted: Bool
    /// A previous recording of the same meeting, deleted only once this one was stopped properly.
    public var replacesFileName: String?

    public init(fileName: String, startedAt: Date, duration: Double? = nil, markers: [AgendaMarker] = [],
                recovered: Bool = false, gaps: [RecordingGap] = [], audioDeleted: Bool = false,
                replacesFileName: String? = nil) {
        self.fileName = fileName
        self.startedAt = startedAt
        self.duration = duration
        self.markers = markers
        self.recovered = recovered
        self.gaps = gaps
        self.audioDeleted = audioDeleted
        self.replacesFileName = replacesFileName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fileName = c.value(.fileName, "")
        startedAt = c.value(.startedAt, Date(timeIntervalSince1970: 0))
        duration = c.optional(.duration)
        markers = c.value(.markers, [])
        recovered = c.value(.recovered, false)
        gaps = c.value(.gaps, [])
        audioDeleted = c.value(.audioDeleted, false)
        replacesFileName = c.optional(.replacesFileName)
    }

    /// True while recording, or after the app was closed during a recording that has not been recovered yet.
    public var isUnfinished: Bool { duration == nil && !audioDeleted }
}

/// What to do with a recording the app was closed during (crash, battery, swiped away).
public enum RecordingRecovery {
    /// `fileDuration` is the length of audio readable from the file, nil if the file is missing or unreadable.
    /// Returns true when something changed.
    @discardableResult
    public static func recover(_ meeting: inout Meeting, fileDuration: Double?) -> Bool {
        guard var rec = meeting.recording, rec.isUnfinished else { return false }
        if let d = fileDuration, d > 0 {
            rec.duration = d
            rec.recovered = true
            // TOP changes after the end of the readable audio cannot be used.
            rec.markers = rec.markers.filter { $0.seconds <= d }
            meeting.recording = rec
        } else {
            meeting.recording = nil
        }
        return true
    }
}

public enum TranscriptionState: String, Codable, Sendable {
    /// Nothing transcribed yet.
    case keine
    case fertig
    /// The device cannot recognise German offline; notes are typed by hand.
    case nichtVerfuegbar
}

// MARK: - Meeting

public struct Meeting: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var vereinName: String
    public var kind: MeetingKind
    public var date: Date
    public var ort: String
    public var beginn: ClockTime?
    public var ende: ClockTime?
    public var versammlungsleitung: String
    public var protokollfuehrung: String
    /// Stimmberechtigte Mitglieder in total (for a board meeting: board members).
    public var mitgliederGesamt: Int?
    /// Stimmberechtigte present.
    public var anwesend: Int?
    public var gaesteAnzahl: Int?
    /// Names or roles of guests, free text.
    public var gaesteNamen: String
    public var einladung: Invitation
    public var agenda: [AgendaItem]
    /// The Satzung's rules, copied from the settings when the meeting was created.
    public var rules: SatzungRules
    public var recording: RecordingInfo?
    public var transcript: [TranscriptSegment]
    public var transcriptionState: TranscriptionState
    /// Pieces of the recording the recogniser could not read; they can be tried again on their own.
    public var untranscribedChunks: [AudioSpan]
    /// How many pieces the last transcription had.
    public var transcriptChunkCount: Int
    public var createdAt: Date

    public init(id: UUID = UUID(), vereinName: String = "", kind: MeetingKind = .mitgliederversammlung, date: Date,
                ort: String = "", beginn: ClockTime? = nil, ende: ClockTime? = nil, versammlungsleitung: String = "",
                protokollfuehrung: String = "", mitgliederGesamt: Int? = nil, anwesend: Int? = nil,
                gaesteAnzahl: Int? = nil, gaesteNamen: String = "", einladung: Invitation = Invitation(),
                agenda: [AgendaItem] = [], rules: SatzungRules = SatzungRules(), recording: RecordingInfo? = nil,
                transcript: [TranscriptSegment] = [], transcriptionState: TranscriptionState = .keine,
                untranscribedChunks: [AudioSpan] = [], transcriptChunkCount: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.vereinName = vereinName
        self.kind = kind
        self.date = date
        self.ort = ort
        self.beginn = beginn
        self.ende = ende
        self.versammlungsleitung = versammlungsleitung
        self.protokollfuehrung = protokollfuehrung
        self.mitgliederGesamt = mitgliederGesamt
        self.anwesend = anwesend
        self.gaesteAnzahl = gaesteAnzahl
        self.gaesteNamen = gaesteNamen
        self.einladung = einladung
        self.agenda = agenda
        self.rules = rules
        self.recording = recording
        self.transcript = transcript
        self.transcriptionState = transcriptionState
        self.untranscribedChunks = untranscribedChunks
        self.transcriptChunkCount = transcriptChunkCount
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        vereinName = c.value(.vereinName, "")
        kind = c.value(.kind, .mitgliederversammlung)
        date = c.value(.date, Date(timeIntervalSince1970: 0))
        ort = c.value(.ort, "")
        beginn = c.optional(.beginn)
        ende = c.optional(.ende)
        versammlungsleitung = c.value(.versammlungsleitung, "")
        protokollfuehrung = c.value(.protokollfuehrung, "")
        mitgliederGesamt = c.optional(.mitgliederGesamt)
        anwesend = c.optional(.anwesend)
        gaesteAnzahl = c.optional(.gaesteAnzahl)
        gaesteNamen = c.value(.gaesteNamen, "")
        einladung = c.value(.einladung, Invitation())
        agenda = c.value(.agenda, [])
        rules = c.value(.rules, SatzungRules())
        recording = c.optional(.recording)
        transcript = c.value(.transcript, [])
        transcriptionState = c.value(.transcriptionState, .keine)
        untranscribedChunks = c.value(.untranscribedChunks, [])
        transcriptChunkCount = c.value(.transcriptChunkCount, 0)
        createdAt = c.value(.createdAt, Date(timeIntervalSince1970: 0))
    }

    /// Numbers the TOPs 1, 2, 3 … in their current order.
    public mutating func renumberAgenda() {
        for i in agenda.indices { agenda[i].number = i + 1 }
    }

    /// Adds a TOP at the end and returns its id.
    @discardableResult
    public mutating func addAgendaItem(title: String) -> UUID {
        let item = AgendaItem(number: agenda.count + 1, title: title)
        agenda.append(item)
        return item.id
    }

    public func item(_ id: UUID) -> AgendaItem? { agenda.first { $0.id == id } }

    /// End time estimated from the start and the length of the recording (rounded up to the minute).
    public var suggestedEnde: ClockTime? {
        guard let beginn, let duration = recording?.duration, duration > 0 else { return nil }
        return beginn.adding(minutes: Int((duration / 60).rounded(.up)))
    }

    /// Short line for lists: "Jahreshauptversammlung · 13.03.2026".
    public var listTitle: String { "\(kind.title) · \(GermanFormat.shortDate(date))" }
}

// MARK: - Tolerant decoding

extension KeyedDecodingContainer {
    /// The stored value, or `fallback` when the key is missing or holds something unreadable.
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        if let v = (try? decodeIfPresent(T.self, forKey: key)) ?? nil { return v }
        return fallback()
    }

    func optional<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}
