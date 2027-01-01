import Foundation

/// A believable Oberstufe week in Hessen (E1/E2, then the Qualifikationsphase), relative to `now`.
/// Used for screenshots and "Beispiel ansehen".
public enum SampleData {
    /// A typed note with formatting.
    static func effi(subject: UUID, at date: Date) -> Note {
        let body = """
            Figuren und ihre Ziele
            Hauptfiguren
            • Effi: 17 Jahre, lebhaft, „Tochter der Luft“, heiratet Innstetten auf Wunsch der Eltern.
            • Innstetten: Landrat, 38, ehrgeizig, früher Verehrer von Effis Mutter.
            • Crampas: Major, Frauenheld, Affäre mit Effi in Kessin.
            Für die Klausur
            ☑ Kapitel 1 bis 15 gelesen
            ☐ Zitate zum Spuk heraussuchen
            ☐ Duell: Warum fordert Innstetten Crampas nach sechs Jahren noch?
            """
        let ns = body as NSString
        func span(_ s: TextStyle, _ words: String) -> TextSpan {
            let r = ns.range(of: words)
            return TextSpan(s, start: r.location, length: r.length)
        }
        return Note(subjectID: subject, title: "Effi Briest: Figuren", body: body, addedAt: date, format: TextFormat(spans: [
            span(.title, "Figuren und ihre Ziele"), span(.heading, "Hauptfiguren"), span(.heading, "Für die Klausur"),
            span(.bold, "Effi:"), span(.bold, "Innstetten:"), span(.bold, "Crampas:"),
            span(.highlight, "heiratet Innstetten auf Wunsch der Eltern"), span(.italic, "nach sechs Jahren noch"),
        ]))
    }

    /// A notebook; the app adds the strokes of its first page (`SampleInk`) and reads them like real handwriting.
    static func tangent(subject: UUID, at date: Date) -> Note {
        var n = Note.notebook(subjectID: subject, title: "Heft Analysis", paper: .grid, at: date)
        let merke = PageText(x: 318, y: 640, text: "Merke: In P haben f und t\ndieselbe Steigung.", size: 15, bold: true, color: 2)
        n.notebook = Notebook(pages: [NotebookPage(paper: .grid, texts: [merke], needsReading: true), NotebookPage(paper: .ruled)])
        n.syncNotebookText()
        return n
    }

    public static func make(now: Date, calendar: Calendar = Schedule.germanCalendar()) -> AppData {
        let ma = Subject(name: "Mathe LK", short: "MA", colorIndex: 0, aliases: ["Mathematik"])
        let de = Subject(name: "Deutsch", short: "DE", colorIndex: 1)
        let en = Subject(name: "Englisch", short: "EN", colorIndex: 2)
        let bio = Subject(name: "Biologie", short: "BI", colorIndex: 3)
        let ge = Subject(name: "Geschichte", short: "GE", colorIndex: 4)
        let ph = Subject(name: "Physik", short: "PH", colorIndex: 5)

        let today = calendar.startOfDay(for: now)
        // School days only: a weekend moves forward (or back, for past dates) to the nearest weekday.
        func day(_ n: Int, _ h: Int? = nil, _ m: Int = 0) -> Date {
            var d = calendar.date(byAdding: .day, value: n, to: today)!
            let wd = calendar.component(.weekday, from: d) // 1 = Sunday, 7 = Saturday
            if wd == 7 { d = calendar.date(byAdding: .day, value: n < 0 ? -1 : 2, to: d)! }
            if wd == 1 { d = calendar.date(byAdding: .day, value: n < 0 ? -2 : 1, to: d)! }
            guard let h else { return d }
            return calendar.date(bySettingHour: h, minute: m, second: 0, of: d)!
        }
        let earlier = now.addingTimeInterval(-3 * 3600)
        let lastWeek = now.addingTimeInterval(-6 * 86400)
        let weeksAgo = now.addingTimeInterval(-19 * 86400)

        // Not a perfect student: one thing overdue for days, a ticked-off item next to an open one, an import
        // nobody sorted into a subject yet, homework handed in ahead of time and old homework never ticked.
        let deadlines: [Deadline] = [
            Deadline(subjectID: en.id, title: "Essay „The American Dream“ hochladen", kind: .abgabe, due: day(-1, 23, 59), source: .calendar, externalID: "moodle-4411", addedAt: lastWeek, course: "Q1 Englisch GK Wei"),
            Deadline(subjectID: ge.id, title: "Lektüre Kap. 3 Kolb, Fragen 1–4", kind: .hausaufgabe, due: day(-4, 8, 0), addedAt: weeksAgo),
            Deadline(subjectID: bio.id, title: "Protokoll Enzymversuch (Katalase)", kind: .abgabe, due: day(0, 23, 59), source: .calendar, externalID: "moodle-4420", addedAt: lastWeek, course: "Q1 Bio LK Sto"),
            Deadline(subjectID: ma.id, title: "Ü-Blatt 7 Kettenregel, S. 84 Nr. 3–7", kind: .hausaufgabe, due: day(1, 7, 45), addedAt: lastWeek),
            Deadline(subjectID: ma.id, title: "Ü-Blatt 6 Produktregel", kind: .hausaufgabe, due: day(-6, 7, 45), done: true, addedAt: weeksAgo),
            Deadline(subjectID: de.id, title: "Referat Effi Briest, Kap. 1–12", kind: .referat, due: day(4, 9, 40), addedAt: lastWeek),
            Deadline(subjectID: de.id, title: "Gedichtanalyse Eichendorff abgeben", kind: .abgabe, due: day(2, 9, 40), done: true, addedAt: lastWeek),
            Deadline(subjectID: ma.id, title: "Klausur Analysis: Ableitungen", kind: .klausur, due: day(5, 7, 45), source: .calendar, externalID: "untis-k-118", addedAt: earlier),
            Deadline(subjectID: nil, title: "Planspiel Bundestag: Rollenprofil hochladen", kind: .abgabe, due: day(6, 18, 0), source: .calendar, externalID: "moodle-4439", addedAt: earlier, course: "Q1-PoWi-GK-Hen"),
            Deadline(subjectID: ph.id, title: "Test Induktion", kind: .test, due: day(8, 11, 30), source: .calendar, externalID: "untis-k-121", addedAt: earlier),
            Deadline(subjectID: ge.id, title: "Quellenanalyse Weimarer Verfassung", kind: .abgabe, due: day(7), allDay: true, source: .calendar, externalID: "moodle-4432", addedAt: earlier, course: "Q1 Geschichte GK Kol"),
            Deadline(subjectID: en.id, title: "Klausur Englisch", kind: .klausur, due: day(12, 9, 40), source: .calendar, externalID: "untis-k-125", addedAt: earlier),
            Deadline(subjectID: bio.id, title: "Präsentation Neurobiologie", kind: .referat, due: day(33, 11, 30), addedAt: lastWeek),
        ]

        // Grades: the current Halbjahr (Q1.1 from August to January, Q1.2 from February to July) and the one
        // before it in Mathe, each dated inside its own half of the school year so dates and Halbjahr agree.
        let month = calendar.component(.month, from: today)
        let schoolYear = calendar.component(.year, from: today) - (month >= 8 ? 0 : 1) // year the school year began
        func first(_ m: Int, _ y: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: 1))! }
        let secondHalf = (2...7).contains(month)
        let halbjahr: Halbjahr = secondHalf ? .q12 : .q11
        let currentStart = secondHalf ? first(2, schoolYear + 1) : first(8, schoolYear)
        let previous: Halbjahr = secondHalf ? .q11 : .e2
        let previousStart = secondHalf ? first(8, schoolYear) : first(2, schoolYear)
        /// A school day at `f` (0...1) of the way from `start` to `end`, never before `start` or after `end`.
        func at(_ f: Double, _ start: Date, _ end: Date) -> Date {
            var d = calendar.startOfDay(for: start.addingTimeInterval(end.timeIntervalSince(start) * f))
            let wd = calendar.component(.weekday, from: d)
            if wd == 7 || wd == 1 { d = calendar.date(byAdding: .day, value: wd == 7 ? -1 : -2, to: d)! }
            if d < start { d = calendar.date(byAdding: .day, value: 3, to: d)! } // Friday before the start → Monday
            return min(max(d, start), end)
        }
        func thisHalf(_ f: Double) -> Date { at(f, currentStart, today) }
        func lastHalf(_ f: Double) -> Date { at(f, previousStart, currentStart.addingTimeInterval(-86400)) }
        let grades: [Grade] = [
            Grade(subjectID: ma.id, points: 9, kind: .klausur, title: "1. Klausur: Funktionen", date: thisHalf(0.6), halbjahr: halbjahr),
            Grade(subjectID: ma.id, points: 12, kind: .muendlich, title: "Mündlich 1. Quartal", date: thisHalf(0.45), halbjahr: halbjahr),
            Grade(subjectID: ma.id, points: 7, kind: .sonstige, title: "Test Ableitungsregeln", date: thisHalf(0.85), halbjahr: halbjahr),
            Grade(subjectID: ma.id, points: 11, kind: .sonstige, title: "Kurzvortrag Extremwerte", date: thisHalf(0.93), halbjahr: halbjahr),
            Grade(subjectID: de.id, points: 13, kind: .klausur, title: "Erörterung", date: thisHalf(0.7), halbjahr: halbjahr),
            Grade(subjectID: de.id, points: 10, kind: .muendlich, date: thisHalf(0.5), halbjahr: halbjahr),
            Grade(subjectID: en.id, points: 7, kind: .klausur, title: "Mediation + Comment", date: thisHalf(0.75), halbjahr: halbjahr),
            Grade(subjectID: en.id, points: 9, kind: .muendlich, date: thisHalf(0.48), halbjahr: halbjahr),
            Grade(subjectID: en.id, points: 8, kind: .sonstige, title: "Vokabeltest Unit 2", date: thisHalf(0.88), halbjahr: halbjahr),
            Grade(subjectID: bio.id, points: 13, kind: .muendlich, date: thisHalf(0.55), halbjahr: halbjahr),
            Grade(subjectID: ma.id, points: 8, kind: .klausur, title: "Klausur Stochastik", date: lastHalf(0.3), halbjahr: previous),
            Grade(subjectID: ma.id, points: 10, kind: .klausur, title: "Klausur Exponentialfunktionen", date: lastHalf(0.7), halbjahr: previous),
            Grade(subjectID: ma.id, points: 11, kind: .muendlich, date: lastHalf(0.8), halbjahr: previous),
        ]

        let notes: [Note] = [
            Note(subjectID: ma.id, title: "Kettenregel", body: """
                Kettenregel: (f(g(x)))' = f'(g(x)) · g'(x), also äußere Ableitung mal innere Ableitung.
                Beispiel: (3x² + 1)⁴ ableiten → 4·(3x² + 1)³ · 6x = 24x·(3x² + 1)³.
                Typischer Fehler: die innere Ableitung vergessen.
                Bei e-Funktionen: (e^(2x))' = 2·e^(2x).
                """, addedAt: lastWeek),
            Note(subjectID: ma.id, title: "Produktregel", body: """
                Produktregel: (u·v)' = u'·v + u·v'.
                Beispiel: (x²·sin x)' = 2x·sin x + x²·cos x.
                Kombination mit Kettenregel: erst Produktregel, dann jede Ableitung einzeln mit Kettenregel.
                """, addedAt: lastWeek),
            Note(subjectID: ma.id, title: "Klausurstoff laut Herrn Albrecht", body: """
                Klausurstoff: Ableitungsregeln (Potenz-, Faktor-, Summen-, Produkt-, Kettenregel), Tangentengleichung, Extrem- und Wendepunkte.
                Kein Taschenrechner im Pflichtteil, Merkhilfe ist erlaubt.
                """, addedAt: earlier),
            effi(subject: de.id, at: lastWeek),
            tangent(subject: ma.id, at: earlier),
            Note(subjectID: bio.id, title: "Enzyme", body: """
                Enzyme senken die Aktivierungsenergie, werden selbst nicht verbraucht.
                Schlüssel-Schloss-Prinzip: Substrat passt ins aktive Zentrum.
                Optimum: Temperatur etwa 37 °C, über ca. 45 °C denaturiert das Protein.
                """, addedAt: lastWeek),
        ]

        let q = ChatMessage(subjectID: ma.id, role: .student, text: "Wie geht nochmal die Kettenregel?", at: earlier)
        let a = ChatMessage(subjectID: ma.id, role: .tutor, text: """
            Aus deinen Dateien:
            • Kettenregel: (f(g(x)))' = f'(g(x)) · g'(x), also äußere Ableitung mal innere Ableitung.
            • Beispiel: (3x² + 1)⁴ ableiten → 4·(3x² + 1)³ · 6x = 24x·(3x² + 1)³.
            • Typischer Fehler: die innere Ableitung vergessen.
            """, sources: ["Kettenregel"], at: earlier.addingTimeInterval(2))

        // Double lessons, a free period, one that is cancelled this week, a lab course every other week.
        let times = [(465, 555), (580, 670), (690, 780), (840, 930)]
        let plan: [[(Subject?, String)?]] = [
            [(ge, "B 112"), (de, "A 204"), (bio, "Bio 1")],
            [(ma, "A 117"), (en, "A 210"), (ph, "Ph 2"), (nil, "Halle 1")],
            [(bio, "Bio 1"), (ma, "A 117"), (de, "A 204")],
            [(en, "A 210"), (ph, "Ph 2"), (ge, "B 112"), (bio, "Bio 2")],
            [(ma, "A 117"), (de, "A 204"), (ph, "Ph 2")],
        ]
        var lessons: [Lesson] = []
        for (d, row) in plan.enumerated() {
            for (i, x) in row.enumerated() {
                guard let (subject, room) = x else { continue }
                lessons.append(Lesson(subjectID: subject?.id, title: subject == nil ? "Sport" : d == 3 && i == 3 ? "Praktikum" : "", room: room, weekday: d + 1, start: times[i].0, end: times[i].1,
                                      weeks: d == 3 && i == 3 ? Timetable.rhythm(day(0), calendar) : .every))
            }
        }
        if let i = lessons.firstIndex(where: { $0.weekday == 5 && $0.subjectID == de.id }), let friday = Timetable.days(of: day(0), calendar).dropFirst(4).first {
            lessons[i].skipped = [Timetable.dayNumber(friday, calendar)]
        }

        var all = AppData(subjects: [ma, de, en, bio, ge, ph], deadlines: deadlines, notes: notes, messages: [q, a],
                       calendarURL: "https://moodle.example-gymnasium.de/calendar/export_execute.php",
                       lastImport: earlier, lastSeenFeed: now.addingTimeInterval(-86400),
                       allowance: DailyAllowance(limit: 15, day: "", used: 0), grades: grades,
                       bundesland: .hessen)
        all.lessons = lessons
        return all
    }
}
