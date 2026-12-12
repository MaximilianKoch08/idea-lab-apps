import Foundation

/// A believable Oberstufe week, relative to `now`. Used for screenshots and "Beispiel ansehen".
public enum SampleData {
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

        let deadlines: [Deadline] = [
            Deadline(subjectID: en.id, title: "Essay „The American Dream“ hochladen", kind: .abgabe, due: day(-1, 23, 59), source: .calendar, externalID: "moodle-4411", addedAt: lastWeek),
            Deadline(subjectID: bio.id, title: "Protokoll Enzymversuch", kind: .abgabe, due: day(0, 23, 59), source: .calendar, externalID: "moodle-4420", addedAt: lastWeek),
            Deadline(subjectID: ma.id, title: "Übungsblatt 7: Kettenregel", kind: .hausaufgabe, due: day(1, 7, 45), addedAt: lastWeek),
            Deadline(subjectID: de.id, title: "Referat Effi Briest, Kap. 1–12", kind: .referat, due: day(4, 9, 40), addedAt: lastWeek),
            Deadline(subjectID: ma.id, title: "Klausur Analysis: Ableitungen", kind: .klausur, due: day(5, 7, 45), source: .calendar, externalID: "untis-k-118", addedAt: earlier),
            Deadline(subjectID: ph.id, title: "Test Induktion", kind: .test, due: day(8, 11, 30), source: .calendar, externalID: "untis-k-121", addedAt: earlier),
            Deadline(subjectID: ge.id, title: "Quellenanalyse Weimarer Verfassung", kind: .abgabe, due: day(7), allDay: true, source: .calendar, externalID: "moodle-4432", addedAt: earlier),
            Deadline(subjectID: en.id, title: "Klausur Englisch", kind: .klausur, due: day(12, 9, 40), source: .calendar, externalID: "untis-k-125", addedAt: earlier),
            Deadline(subjectID: bio.id, title: "GFS Neurobiologie", kind: .referat, due: day(33, 11, 30), addedAt: lastWeek),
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
            Note(subjectID: de.id, title: "Effi Briest: Figuren", body: """
                Effi: 17 Jahre, lebhaft, „Tochter der Luft“, heiratet Innstetten auf Wunsch der Eltern.
                Innstetten: Landrat, 38, ehrgeizig, früher Verehrer von Effis Mutter.
                Crampas: Major, Frauenheld, Affäre mit Effi in Kessin.
                """, addedAt: lastWeek),
            Note(subjectID: bio.id, title: "Enzyme", body: """
                Enzyme senken die Aktivierungsenergie, werden selbst nicht verbraucht.
                Schlüssel-Schloss-Prinzip: Substrat passt ins aktive Zentrum.
                Optimum: Temperatur etwa 37 °C, über ca. 45 °C denaturiert das Protein.
                """, addedAt: lastWeek),
        ]

        let q = ChatMessage(subjectID: ma.id, role: .student, text: "Wie geht nochmal die Kettenregel?", at: earlier)
        let a = ChatMessage(subjectID: ma.id, role: .tutor, text: """
            Aus deinen Notizen:
            • Kettenregel: (f(g(x)))' = f'(g(x)) · g'(x), also äußere Ableitung mal innere Ableitung.
            • Beispiel: (3x² + 1)⁴ ableiten → 4·(3x² + 1)³ · 6x = 24x·(3x² + 1)³.
            • Typischer Fehler: die innere Ableitung vergessen.
            """, sources: ["Kettenregel"], at: earlier.addingTimeInterval(2))

        return AppData(subjects: [ma, de, en, bio, ge, ph], deadlines: deadlines, notes: notes, messages: [q, a],
                       calendarURL: "https://moodle.example-gymnasium.de/calendar/export_execute.php",
                       lastImport: earlier, lastSeenFeed: now.addingTimeInterval(-86400),
                       allowance: DailyAllowance(limit: 15, day: "", used: 0))
    }
}
