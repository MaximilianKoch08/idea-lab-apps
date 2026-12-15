import Foundation

/// Everything the app keeps: meetings and settings, in one JSON file.
public struct AppData: Codable, Equatable, Sendable {
    public var version: Int
    public var meetings: [Meeting]
    public var settings: AppSettings

    public init(meetings: [Meeting] = [], settings: AppSettings = AppSettings()) {
        version = 1
        self.meetings = meetings
        self.settings = settings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.value(.version, 1)
        // A single unreadable meeting must not take the others with it.
        if let wrapped = try? c.decode([Lossy<Meeting>].self, forKey: .meetings) {
            meetings = wrapped.compactMap(\.value)
        } else {
            meetings = []
        }
        settings = c.value(.settings, AppSettings())
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public func encoded() throws -> Data { try AppData.encoder().encode(self) }

    /// Throws for anything that is not an AppData JSON object.
    public static func decode(_ data: Data) throws -> AppData { try decoder().decode(AppData.self, from: data) }

    /// Meetings, newest first.
    public var sortedMeetings: [Meeting] { meetings.sorted { $0.date > $1.date } }
}

/// Decodes an element or gives nil instead of failing the whole array.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// Reads and writes `AppData`. A file that exists but cannot be read is moved aside, never overwritten.
public final class MeetingStore {
    public enum LoadOutcome: Equatable {
        case empty
        case loaded
        /// The file was damaged; a copy is at `backup` and the app starts empty.
        case damaged(backup: URL)
        /// The file was damaged and could not be moved; saving is blocked so it is not lost.
        case damagedNotMoved
    }

    public let fileURL: URL
    /// Where copies of damaged files go (the app's Documents folder, so users can reach them in the Files app).
    public let backupDirectory: URL
    public private(set) var savingBlocked = false

    public init(fileURL: URL, backupDirectory: URL? = nil) {
        self.fileURL = fileURL
        self.backupDirectory = backupDirectory ?? fileURL.deletingLastPathComponent()
    }

    public func load(now: Date = Date()) -> (data: AppData, outcome: LoadOutcome) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return (AppData(), .empty) }
        do {
            let raw = try Data(contentsOf: fileURL)
            return (try AppData.decode(raw), .loaded)
        } catch {
            let target = backupDirectory.appendingPathComponent(MeetingStore.backupName(now: now))
            do {
                try fm.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.moveItem(at: fileURL, to: target)
                savingBlocked = false
                return (AppData(), .damaged(backup: target))
            } catch {
                savingBlocked = true
                return (AppData(), .damagedNotMoved)
            }
        }
    }

    public enum SaveError: Error, Equatable {
        case blocked
    }

    public func save(_ data: AppData) throws {
        guard !savingBlocked else { throw SaveError.blocked }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.encoded().write(to: fileURL, options: .atomic)
    }

    /// "vereinsprotokoll-beschaedigt-20261215-142233.json"
    public static func backupName(now: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = GermanFormat.berlin
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        return String(format: "vereinsprotokoll-beschaedigt-%04d%02d%02d-%02d%02d%02d.json",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}
