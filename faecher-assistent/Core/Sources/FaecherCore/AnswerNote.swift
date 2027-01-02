import Foundation

/// An answer of the assistant as a piece of a typed note: who wrote it, the answer, and where it comes from.
public enum AnswerNote {
    /// Dates and "Dazu steht nichts" are nothing to keep.
    public static func isWorthKeeping(_ m: ChatMessage) -> Bool {
        m.role == .tutor && !m.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!m.sources.isEmpty || m.origin == .cloud || m.origin == .model)
    }

    /// The question an answer belongs to.
    public static func question(for m: ChatMessage, in messages: [ChatMessage]) -> String {
        messages.filter { $0.role == .student && Chats.id(of: $0) == Chats.id(of: m) && $0.subjectID == m.subjectID && $0.at <= m.at }.max { $0.at < $1.at }?.text ?? ""
    }

    public static func title(_ question: String) -> String {
        let line = question.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return "Antwort des Assistenten" }
        return line.count > 70 ? String(line.prefix(69)) + "…" : line
    }

    /// Typed notes can take one in. Pages, files and text read from a scan stay as they are.
    public static func canTake(_ n: Note) -> Bool { n.notebook == nil && n.fileName == nil && (n.source ?? .typed) == .typed }

    /// It was written from a file that is locked for the assistant now: then the note must not tell it again.
    public static func isFromLocked(_ m: ChatMessage, notes: [Note]) -> Bool {
        let used = Set((m.seen ?? []) + (m.refs ?? []).map(\.note))
        return notes.contains { used.contains($0.id) && !$0.isReadByAssistant }
    }

    /// `subjects`: for each source the subject to name, or "".
    public static func note(_ m: ChatMessage, question: String, subject: UUID, subjects: [String] = [], isLocked: Bool = false, now: Date, calendar: Calendar = Schedule.germanCalendar()) -> Note {
        var out = Piece()
        out.add(m, subjects, calendar)
        var n = Note(subjectID: subject, title: title(question), body: out.text, addedAt: now, source: .typed, format: TextFormat(spans: out.spans))
        if isLocked { n.readByAssistant = false }
        return n
    }

    /// Below what is there, with the question as a heading.
    public static func append(_ m: ChatMessage, question: String, subjects: [String] = [], to note: inout Note, calendar: Calendar = Schedule.germanCalendar()) {
        var out = Piece()
        while note.body.last?.isWhitespace == true { note.body.removeLast() }
        out.text = note.body
        if !out.text.isEmpty { out.text += "\n\n" }
        out.add(title(question), .heading)
        out.text += "\n"
        out.add(m, subjects, calendar)
        note.body = out.text
        note.format = TextFormat(spans: (note.format?.spans ?? []) + out.spans, length: note.body.utf16.count)
    }

    static func origin(_ m: ChatMessage, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: m.at), day = "\(c.day ?? 0).\(c.month ?? 0).\(c.year ?? 0)"
        switch m.origin {
        case .cloud: return "Vom Assistenten (\(m.model ?? "KI")), \(day). Kann Fehler enthalten."
        case .model: return "Vom Assistenten (Apple Intelligence), \(day). Kann Fehler enthalten."
        default: return "Vom Assistenten in deinen Dateien gefunden, \(day)."
        }
    }

    private struct Piece {
        var text = "", spans: [TextSpan] = []

        mutating func add(_ s: String, _ style: TextStyle? = nil) {
            if let style { spans.append(TextSpan(style, start: text.utf16.count, length: s.utf16.count)) }
            text += s
        }

        mutating func add(_ m: ChatMessage, _ subjects: [String], _ calendar: Calendar) {
            add(AnswerNote.origin(m, calendar), .italic)
            text += "\n\n"
            let answer = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if m.origin == .cloud { addMarked(answer) } else { add(answer) }
            guard !m.sources.isEmpty else { return }
            text += "\n\n"
            add(m.sources.count == 1 ? "Quelle" : "Quellen", .bold)
            for (i, s) in m.sources.enumerated() {
                add("\n" + (s.hasPrefix("[") ? "" : "• ") + s + (subjects.indices.contains(i) && !subjects[i].isEmpty ? " · \(subjects[i])" : ""))
            }
        }

        /// The strong model marks with **stars**; lists get the dot the editor knows.
        private mutating func addMarked(_ answer: String) {
            for (i, line) in answer.components(separatedBy: "\n").enumerated() {
                if i > 0 { text += "\n" }
                var line = line
                if line.hasPrefix("- ") || line.hasPrefix("* ") { line = "• " + line.dropFirst(2) }
                let parts = line.components(separatedBy: "**")
                // An odd star is one that means itself.
                guard parts.count % 2 == 1 else { add(line); continue }
                for (k, p) in parts.enumerated() { add(p, k % 2 == 1 && !p.isEmpty ? .bold : nil) }
            }
        }
    }
}
