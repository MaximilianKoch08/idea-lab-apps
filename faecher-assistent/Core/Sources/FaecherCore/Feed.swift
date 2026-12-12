import Foundation

/// The "Was ist neu" list on the overview: what changed since the student last looked, and what is coming up.
public struct FeedItem: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case overdue, dueSoon, imported, noteAdded }
    public var id: String
    public var kind: Kind
    public var subjectID: UUID?
    public var title: String
    public var detail: String
    public var date: Date
}

public struct AppData: Codable, Equatable, Sendable {
    public var subjects: [Subject]
    public var deadlines: [Deadline]
    public var notes: [Note]
    public var messages: [ChatMessage]
    public var calendarURL: String?
    public var lastImport: Date?
    public var lastSeenFeed: Date?
    public var allowance: DailyAllowance

    public init(subjects: [Subject] = [], deadlines: [Deadline] = [], notes: [Note] = [], messages: [ChatMessage] = [],
                calendarURL: String? = nil, lastImport: Date? = nil, lastSeenFeed: Date? = nil,
                allowance: DailyAllowance = DailyAllowance()) {
        self.subjects = subjects
        self.deadlines = deadlines
        self.notes = notes
        self.messages = messages
        self.calendarURL = calendarURL
        self.lastImport = lastImport
        self.lastSeenFeed = lastSeenFeed
        self.allowance = allowance
    }

    public func subject(_ id: UUID?) -> Subject? {
        guard let id else { return nil }
        return subjects.first { $0.id == id }
    }

    /// Removes a subject and everything that belongs only to it. Its deadlines stay, without a subject.
    public mutating func removeSubject(_ id: UUID) {
        subjects.removeAll { $0.id == id }
        notes.removeAll { $0.subjectID == id }
        messages.removeAll { $0.subjectID == id }
        for i in deadlines.indices where deadlines[i].subjectID == id { deadlines[i].subjectID = nil }
    }

    public static func decode(_ data: Data) -> AppData {
        (try? JSONDecoder().decode(AppData.self, from: data)) ?? AppData()
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }
}

public enum FeedBuilder {
    /// Overdue first, then the next 3 days, then what arrived since `since` (imports and notes), newest first.
    public static func build(_ data: AppData, now: Date, since: Date?, schedule: Schedule = Schedule()) -> [FeedItem] {
        var out: [FeedItem] = []
        let name: (UUID?) -> String = { data.subject($0)?.name ?? "Ohne Fach" }

        for d in data.deadlines where schedule.isOverdue(d, now: now) {
            out.append(FeedItem(id: "o-\(d.id)", kind: .overdue, subjectID: d.subjectID, title: d.title,
                                detail: "\(name(d.subjectID)) · \(d.kind.label) · \(schedule.relativeLabel(for: d.due, now: now)) überfällig",
                                date: d.due))
        }
        let soon = data.deadlines.filter {
            !$0.done && !schedule.isOverdue($0, now: now) && schedule.dayDistance(from: now, to: $0.due) <= 3
        }.sorted { $0.due < $1.due }
        for d in soon {
            out.append(FeedItem(id: "s-\(d.id)", kind: .dueSoon, subjectID: d.subjectID, title: d.title,
                                detail: "\(name(d.subjectID)) · \(d.kind.label) · \(schedule.relativeLabel(for: d.due, now: now))",
                                date: d.due))
        }

        guard let since else { return out }
        var fresh: [FeedItem] = []
        let imported = data.deadlines.filter { $0.source == .calendar && $0.addedAt > since && !$0.done }
        for d in imported.sorted(by: { $0.due < $1.due }).prefix(8) {
            fresh.append(FeedItem(id: "i-\(d.id)", kind: .imported, subjectID: d.subjectID, title: d.title,
                                  detail: "\(name(d.subjectID)) · \(d.kind.label) · \(schedule.shortDate(d))",
                                  date: d.addedAt))
        }
        for n in data.notes where n.addedAt > since {
            fresh.append(FeedItem(id: "n-\(n.id)", kind: .noteAdded, subjectID: n.subjectID, title: n.title,
                                  detail: "\(name(n.subjectID)) · neue Notiz", date: n.addedAt))
        }
        out += fresh.sorted { $0.date > $1.date }
        return out
    }
}
