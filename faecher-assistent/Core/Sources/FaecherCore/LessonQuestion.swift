import Foundation

/// "Was habe ich morgen?", "Wo ist heute Physik?": answered from the timetable, never by a model.
public enum LessonQuestion {
    private static let plan: Set<String> = ["stundenplan", "unterricht", "stunden", "vorlesung", "vorlesungen", "raum", "hörsaal"]

    /// nil: it asks for something else, or there is no timetable.
    public static func answer(_ question: String, in data: AppData, now: Date, calendar: Calendar = Schedule.germanCalendar()) -> TutorReply? {
        let words = DateQuestion.words(question), me = words.contains { ["ich", "wir"].contains($0) }, have = words.contains { ["habe", "hab", "haben"].contains($0) }
        let span = TimeSpan(words, now: now), isNext = words.contains { $0.hasPrefix("nächst") }
        guard !data.lessons.isEmpty || !data.calendarLessons.isEmpty, words.count <= 12, !words.contains(where: DateQuestion.isDeadlineWord),
              !DateQuestion.asksAboutContent(words), words.last != "auf" else { return nil }
        let asked = SubjectNames.hits(in: question, subjects: data.subjects).filter { $0.quality >= 2 }.map(\.subject.id)
        let named = words.contains(where: plan.contains), subjects = have && words.contains("fächer")
        // "Was habe ich morgen?", "Habe ich heute Mathe?"
        let plain = have && me && span != nil && words.count <= 6 && (words.first == "was" || !asked.isEmpty)
        let place = words.first == "wo" && !asked.isEmpty && (span != nil || have)
        guard plain || place || (named || subjects) && (span != nil || isNext || words.contains("stundenplan") || words.contains("raum") && !asked.isEmpty) else { return nil }

        func plans(_ from: Date, _ days: Int) -> [DayPlan] {
            (0..<days).compactMap { calendar.date(byAdding: .day, value: $0, to: from) }.map { day in
                var p = Timetable.day(day, in: data, calendar: calendar)
                p.blocks.removeAll { b in !b.isLesson || !asked.isEmpty && !asked.contains { $0 == b.subjectID } }
                return p
            }
        }
        let schedule = Schedule(calendar: calendar)
        func name(_ d: Date) -> String {
            schedule.shortDate(Deadline(subjectID: nil, title: "", kind: .sonstiges, due: d, allDay: true)) + ", " + schedule.relativeLabel(for: d, now: now)
        }
        func lines(_ p: DayPlan) -> String {
            p.blocks.sorted { $0.start < $1.start }.map { b in
                "• \(b.time) \(b.title)" + (b.room.isEmpty ? "" : " (\(b.room))") + (b.isCancelled ? ": fällt aus" : "") + b.due.filter { !$0.done }.map { ", \($0.title)" }.joined()
            }.joined(separator: "\n")
        }
        let whose = asked.compactMap { data.subject($0)?.name }.joined(separator: " und ")
        let found: [DayPlan]
        if let span {
            found = plans(span.start, max(calendar.dateComponents([.day], from: span.start, to: span.end).day ?? 1, 1)).filter { !$0.blocks.isEmpty }
            if found.isEmpty {
                let next = plans(span.end, 21).first { !$0.blocks.isEmpty }
                return TutorReply(text: "\(span.label) steht \(whose.isEmpty ? "nichts" : "kein \(whose)") im Stundenplan." + (next.map { "\n\nDas nächste Mal, \(name($0.date)):\n" + lines($0) } ?? ""), sources: [])
            }
        } else {
            let minute = Timetable.minutes(now, calendar)
            found = plans(now, 21).map { p in
                guard calendar.isDate(p.date, inSameDayAs: now) else { return p }
                var p = p
                p.blocks.removeAll { $0.end <= minute }
                return p
            }.filter { !$0.blocks.isEmpty }.prefix(1).map { $0 }
            guard !found.isEmpty else { return TutorReply(text: "In den nächsten drei Wochen steht \(whose.isEmpty ? "nichts" : "kein \(whose)") im Stundenplan.", sources: []) }
        }
        return TutorReply(text: found.map { name($0.date) + ":\n" + lines($0) }.joined(separator: "\n\n"), sources: [])
    }
}
