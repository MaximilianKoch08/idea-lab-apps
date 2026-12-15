import Foundation

/// A realistic club for screenshots, the example and the tests: Kleingartenverein Am Mühlbach e.V. in Leipzig.
public enum SampleData {
    public enum Stage {
        /// Agenda prepared, nothing recorded.
        case geplant
        /// Recorded and transcribed; the last vote is still a draft and texts are automatic drafts.
        case pruefen
        /// Ready to sign, except the end time.
        case fertig
    }

    public static let verein = "Kleingartenverein Am Mühlbach e.V."
    public static let ort = "Vereinsheim, Am Mühlbach 12, 04179 Leipzig"

    public static var settings: AppSettings {
        AppSettings(vereinName: verein, protokollfuehrung: "Monika Seidel", versammlungsleitung: "Jürgen Albrecht",
                    ort: ort,
                    mitglieder: SatzungRules(quorum: .keine, beschluss: .bgbBeschluss, satzungsaenderung: .bgbSatzungsaenderung),
                    vorstandQuorum: .mehrAlsHaelfte)
    }

    static let topTitles = [
        "Begrüßung und Feststellung der Beschlussfähigkeit",
        "Bericht des Vorstands",
        "Kassenbericht und Bericht der Kassenprüfer",
        "Entlastung des Vorstands",
        "Wahl des Kassenwarts",
        "Erhöhung der Wasserumlage",
        "Verschiedenes",
    ]

    /// When each TOP started, seconds into the recording.
    static let markerSeconds: [Double] = [0, 262, 1318, 2364, 2791, 3637, 6496]
    static let recordingLength: Double = 7342

    /// What was said, as the on-device recogniser would write it.
    public static let spoken: [[String]] = [
        [
            "So, äh, guten Abend zusammen, ich eröffne die Jahreshauptversammlung 2026 und begrüße alle Gartenfreundinnen und Gartenfreunde.",
            "Besonders begrüße ich Herrn Brandt vom Bezirksverband Leipzig als Gast.",
            "Die Einladung ist am 14. Februar fristgerecht per Aushang und per E-Mail rausgegangen.",
            "Laut Anwesenheitsliste sind dreiundzwanzig von einundvierzig stimmberechtigten Mitgliedern da, damit sind wir beschlussfähig.",
            "Gibt es Einwände gegen die Tagesordnung?",
            "Das ist nicht der Fall.",
        ],
        [
            "Also, das Jahr war, äh, ziemlich bewegt.",
            "Wir haben im Frühjahr die Hauptwasserleitung im Weg C erneuert, das hat zwei Arbeitseinsätze und rund 4.300 Euro gekostet.",
            "Drei Parzellen wurden neu verpachtet, auf der Warteliste stehen aktuell sieben Namen.",
            "Genau, und das Sommerfest im August war mit über achtzig Gästen das größte seit Jahren.",
            "Leider ist die Beteiligung an den Gemeinschaftsstunden gesunken, elf Mitglieder haben ihre Stunden nicht geleistet und zahlen dafür 15 Euro je fehlende Stunde.",
            "Die Stadt hat angekündigt, die Pacht ab 2027 um sechs Prozent zu erhöhen.",
            "Gibt es Fragen zum Bericht?",
            "Frau Okafor fragt, wann die Wasseruhren abgelesen werden, das passiert wie immer Ende Oktober.",
        ],
        [
            "Ja, also der Kassenbericht.",
            "Die Einnahmen lagen bei 21.480 Euro, die Ausgaben bei 23.115 Euro, wir haben also ein Minus von 1.635 Euro, äh, das liegt vor allem an der Wasserleitung.",
            "Der Kassenbestand zum 31. Dezember beträgt 8.912 Euro.",
            "Die Kassenprüfer Frau Hoffmann und Herr Yilmaz haben die Kasse am 10. Januar geprüft.",
            "Herr Yilmaz berichtet, dass alle Belege stichprobenartig geprüft wurden und es keine Beanstandungen gibt, die Kasse ist ordentlich geführt.",
            "Die Kassenprüfer empfehlen die Entlastung des Vorstands.",
        ],
        [
            "Herr Yilmaz stellt den Antrag auf Entlastung des Vorstands für das Geschäftsjahr 2025.",
            "Die Vorstandsmitglieder stimmen bei ihrer eigenen Entlastung nicht mit.",
            "Wer ist für die Entlastung?",
            "Wer ist dagegen?",
            "Enthaltungen?",
            "Damit ist der Vorstand mit achtzehn Ja-Stimmen, einer Nein-Stimme und vier Enthaltungen entlastet.",
        ],
        [
            "Unser Kassenwart Herr Peters tritt nach zwölf Jahren nicht wieder an, äh, vielen Dank nochmal, Klaus.",
            "Vorgeschlagen ist Frau Sabine Wendt aus Parzelle 27, sie ist Bankkauffrau und hat sich bereit erklärt.",
            "Weitere Vorschläge gibt es nicht.",
            "Wir stimmen offen per Handzeichen ab, dagegen gibt es keinen Widerspruch.",
            "Frau Wendt ist mit zwanzig Ja-Stimmen, einer Nein-Stimme und zwei Enthaltungen gewählt.",
            "Frau Wendt, nehmen Sie die Wahl an?",
            "Ja, ich nehme die Wahl an.",
        ],
        [
            "Zur Wasserumlage: Durch die neue Leitung und den höheren Wasserpreis der Stadtwerke reicht die bisherige Umlage von 18 Euro je Parzelle nicht mehr.",
            "Der Vorstand beantragt, die Wasserumlage ab der Saison 2026 auf 24 Euro je Parzelle und Jahr zu erhöhen.",
            "Äh, Frau Schubert fragt, ob man nicht nach Verbrauch abrechnen kann.",
            "Herr Peters erklärt, dass dafür an jeder Parzelle eine geeichte Wasseruhr nötig wäre, das kostet etwa 120 Euro pro Uhr.",
            "Also, äh, genau, das schauen wir uns fürs nächste Jahr an.",
            "Herr Lehmann findet die Erhöhung für Rentner zu hoch und schlägt 21 Euro vor, er stellt dazu aber keinen eigenen Antrag.",
            "Wir stimmen jetzt über den Antrag ab.",
            "Der Antrag ist mit vierzehn Ja-Stimmen, sieben Nein-Stimmen und zwei Enthaltungen angenommen.",
        ],
        [
            "Unter Verschiedenes: Der Herbstputz ist am 10. Oktober, Treffpunkt zehn Uhr am Vereinsheim.",
            "Frau Okafor bittet darum, die Hecken zum Weg hin bis Ende Juni zu schneiden.",
            "Der Bezirksverband bietet im April wieder eine Schulung zum Obstbaumschnitt an, Anmeldung bei Herrn Brandt.",
            "Ich schließe die Versammlung und danke allen fürs Kommen.",
        ],
    ]

    /// Protocol texts as the Schriftführerin would finally write them.
    static let finalNotes: [String] = [
        "Der Vorsitzende Jürgen Albrecht eröffnete die Versammlung und begrüßte die Mitglieder sowie Herrn Brandt vom Bezirksverband Leipzig. Gegen die Tagesordnung gab es keine Einwände.",
        "Der Vorsitzende berichtete über das Jahr 2025: Die Hauptwasserleitung im Weg C wurde in zwei Arbeitseinsätzen für rund 4.300 € erneuert. Drei Parzellen wurden neu verpachtet, auf der Warteliste stehen sieben Namen. Elf Mitglieder haben ihre Gemeinschaftsstunden nicht geleistet und zahlen 15 € je fehlende Stunde. Die Stadt erhöht die Pacht ab 2027 um 6 %.",
        "Der Kassenwart Klaus Peters legte den Kassenbericht vor: Einnahmen 21.480 €, Ausgaben 23.115 €, Fehlbetrag 1.635 €, vor allem wegen der Wasserleitung. Kassenbestand am 31.12.2025: 8.912 €. Die Kassenprüfer Frau Hoffmann und Herr Yilmaz haben die Kasse am 10. Januar geprüft und keine Beanstandungen gefunden. Sie empfahlen die Entlastung des Vorstands.",
        "Herr Yilmaz beantragte die Entlastung des Vorstands. Die Vorstandsmitglieder stimmten nicht mit.",
        "Klaus Peters kandidierte nach zwölf Jahren als Kassenwart nicht erneut; die Versammlung dankte ihm. Vorgeschlagen wurde Sabine Wendt (Parzelle 27). Weitere Vorschläge gab es nicht. Gewählt wurde offen per Handzeichen.",
        "Wegen der neuen Leitung und höherer Wasserpreise der Stadtwerke reicht die Umlage von 18 € je Parzelle nicht mehr. Frau Schubert fragte nach einer Abrechnung nach Verbrauch; dafür wären geeichte Wasseruhren für etwa 120 € je Parzelle nötig. Der Vorstand prüft das für 2027. Herr Lehmann hielt die Erhöhung für Rentner zu hoch.",
        "Herbstputz am 10. Oktober, 10 Uhr am Vereinsheim. Die Hecken zum Weg sollen bis Ende Juni geschnitten werden. Der Bezirksverband bietet im April eine Schulung zum Obstbaumschnitt an (Anmeldung bei Herrn Brandt).",
    ]

    /// Fixed ids so screenshot scenes can open a given TOP.
    public static let meetingID = UUID(uuidString: "6F1D2C0A-5B3E-4C1A-9E2D-0A1B2C3D4E01")!
    public static func itemID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "6F1D2C0A-5B3E-4C1A-9E2D-0000000000%02d", n))!
    }

    public static var transcript: [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        for (i, sentences) in spoken.enumerated() {
            let start = markerSeconds[i]
            let end = i + 1 < markerSeconds.count ? markerSeconds[i + 1] : recordingLength
            let step = (end - start) / Double(sentences.count)
            for (k, s) in sentences.enumerated() {
                segments.append(TranscriptSegment(start: start + Double(k) * step + 2, duration: min(step - 3, 12), text: s))
            }
        }
        return segments
    }

    /// The Jahreshauptversammlung of 13 March 2026 at the given stage.
    public static func meeting(stage: Stage, now: Date = GermanFormat.day(2026, 12, 15)) -> Meeting {
        var m = Meeting(
            id: meetingID, vereinName: verein, kind: .jahreshauptversammlung,
            date: GermanFormat.day(2026, 3, 13, hour: 19), ort: ort,
            beginn: ClockTime(hour: 19, minute: 2), ende: nil,
            versammlungsleitung: "Jürgen Albrecht (1. Vorsitzender)", protokollfuehrung: "Monika Seidel (Schriftführerin)",
            mitgliederGesamt: 41, anwesend: 23, gaesteAnzahl: 1, gaesteNamen: "Herr Brandt, Bezirksverband Leipzig",
            einladung: Invitation(date: GermanFormat.day(2026, 2, 14), ordnungsgemaess: true),
            agenda: topTitles.enumerated().map { AgendaItem(id: itemID($0.offset + 1), number: $0.offset + 1, title: $0.element) },
            rules: settings.mitglieder, createdAt: GermanFormat.day(2026, 2, 10))
        if stage == .geplant { return m }

        m.recording = RecordingInfo(
            fileName: "Aufnahme-Jahreshauptversammlung-13-03-2026-190212.caf", startedAt: GermanFormat.day(2026, 3, 13, hour: 19, minute: 2),
            duration: recordingLength,
            markers: markerSeconds.enumerated().map { AgendaMarker(itemID: itemID($0.offset + 1), seconds: $0.element) })
        MeetingAnalysis.apply(transcript: transcript, to: &m)
        if stage == .pruefen {
            // Earlier TOPs already confirmed, the vote on the Wasserumlage still waiting.
            for i in 0..<5 { confirmAll(&m, index: i) }
            m.agenda[4].resolutions[0].antragstext = "Wahl von Sabine Wendt zur Kassenwartin"
            return m
        }
        for i in m.agenda.indices {
            confirmAll(&m, index: i)
            m.agenda[i].notes = finalNotes[i]
            m.agenda[i].summarySource = .manuell
        }
        m.agenda[3].resolutions[0].antragstext = "Dem Vorstand wird für das Geschäftsjahr 2025 Entlastung erteilt."
        m.agenda[4].resolutions[0].antragstext = "Wahl von Sabine Wendt zur Kassenwartin"
        m.agenda[4].resolutions[0].kandidat = "Sabine Wendt"
        m.agenda[5].resolutions[0].antragstext = "Die Wasserumlage wird ab der Saison 2026 von 18 € auf 24 € je Parzelle und Jahr erhöht."
        return m
    }

    static func confirmAll(_ m: inout Meeting, index i: Int) {
        let id = m.agenda[i].id
        for d in m.agenda[i].drafts { MeetingAnalysis.confirmDraft(d, itemID: id, in: &m) }
    }

    /// The list for screenshots: the JHV, a board meeting after it and the next member meeting being prepared.
    public static func data(now: Date = GermanFormat.day(2026, 12, 15)) -> AppData {
        var jhv = meeting(stage: .fertig, now: now)
        jhv.ende = ClockTime(hour: 21, minute: 5)

        var board = Meeting(
            id: UUID(uuidString: "6F1D2C0A-5B3E-4C1A-9E2D-0A1B2C3D4E02")!, vereinName: verein, kind: .vorstandssitzung,
            date: GermanFormat.day(2026, 11, 24, hour: 18, minute: 30), ort: "Vereinsheim",
            beginn: ClockTime(hour: 18, minute: 30), ende: ClockTime(hour: 19, minute: 52),
            versammlungsleitung: "Jürgen Albrecht", protokollfuehrung: "Monika Seidel", mitgliederGesamt: 5, anwesend: 4,
            einladung: Invitation(date: GermanFormat.day(2026, 11, 10), ordnungsgemaess: true),
            agenda: [
                AgendaItem(number: 1, title: "Angebote für Wasseruhren",
                           notes: "Zwei Angebote liegen vor: 118 € und 131 € je Uhr einschließlich Einbau. Der Vorstand holt ein drittes Angebot ein."),
                AgendaItem(number: 2, title: "Vorbereitung der Mitgliederversammlung",
                           notes: "Termin: 6. März 2027. Einladung bis 5. Februar.",
                           resolutions: [Resolution(antragstext: "Die Mitgliederversammlung findet am 6. März 2027 um 19 Uhr im Vereinsheim statt.",
                                                    votes: .einstimmig())]),
            ],
            rules: settings.rules(for: .vorstandssitzung), createdAt: GermanFormat.day(2026, 11, 12))
        board.transcriptionState = .nichtVerfuegbar

        var next = settings.newMeeting(kind: .mitgliederversammlung, date: GermanFormat.day(2027, 3, 6, hour: 19), now: now)
        next.id = UUID(uuidString: "6F1D2C0A-5B3E-4C1A-9E2D-0A1B2C3D4E03")!
        next.mitgliederGesamt = 42
        for t in ["Begrüßung und Feststellung der Beschlussfähigkeit", "Bericht des Vorstands", "Kassenbericht",
                  "Abrechnung des Wassers nach Verbrauch", "Verschiedenes"] {
            next.addAgendaItem(title: t)
        }
        return AppData(meetings: [next, board, jhv], settings: settings)
    }
}
