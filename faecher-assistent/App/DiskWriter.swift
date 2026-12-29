import Foundation

/// Every file of the app is written here, from the main thread or beside it. Each version has a turn, taken when it
/// was made: an older version that arrives late never replaces a newer one, and never brings a deleted file back.
final class DiskWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var last = 0
    private var newest: [String: Int] = [:]

    func turn() -> Int {
        lock.lock()
        defer { lock.unlock() }
        last += 1
        return last
    }

    func write(_ data: Data, to url: URL, turn: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        let folder = url.deletingLastPathComponent()
        guard turn > newest[url.path] ?? 0, turn > newest[folder.path] ?? 0 else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Readable after the first unlock, so a background refresh can read it while the device is locked.
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        newest[url.path] = turn
    }

    /// Deletes a file or a whole folder.
    func remove(_ url: URL, turn: Int) {
        lock.lock()
        defer { lock.unlock() }
        newest[url.path] = turn
        try? FileManager.default.removeItem(at: url)
    }
}
