import Foundation
import Observation
import WohnflaecheCore

@MainActor
@Observable
final class Store {
    var data: AppData
    /// "Beispiel ansehen": the sample flat in memory only; nothing is saved.
    private(set) var isSample = false
    /// Fixed moment for screenshots.
    let fixedNow: Date?
    private let fileURL: URL?

    var now: Date { fixedNow ?? Date() }

    init() {
        fixedNow = nil
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("wohnflaeche.json")
        fileURL = url
        if let raw = try? Data(contentsOf: url) {
            data = AppData.decode(raw)
        } else {
            data = AppData()
        }
    }

    /// Memory-only store (screenshots).
    init(memory: AppData, fixedNow: Date) {
        data = memory
        self.fixedNow = fixedNow
        fileURL = nil
    }

    func save() {
        guard let fileURL, !isSample else { return }
        try? data.encoded().write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Flats

    func flat(_ id: UUID) -> Flat? { data.flats.first { $0.id == id } }

    @discardableResult
    func addFlat(name: String, address: String = "", contractArea: Double?) -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let flat = Flat(name: trimmed.isEmpty ? "Meine Wohnung" : trimmed, address: address,
                        contractArea: contractArea, createdAt: now)
        data.flats.append(flat)
        save()
        return flat.id
    }

    func updateFlat(_ flat: Flat) {
        guard let i = data.flats.firstIndex(where: { $0.id == flat.id }) else { return }
        data.flats[i] = flat
        save()
    }

    func deleteFlat(_ id: UUID) {
        data.flats.removeAll { $0.id == id }
        save()
    }

    // MARK: Rooms

    func upsertRoom(_ room: Room, in flatID: UUID) {
        guard let i = data.flats.firstIndex(where: { $0.id == flatID }) else { return }
        if let j = data.flats[i].rooms.firstIndex(where: { $0.id == room.id }) {
            data.flats[i].rooms[j] = room
        } else {
            data.flats[i].rooms.append(room)
        }
        save()
    }

    func deleteRoom(_ roomID: UUID, in flatID: UUID) {
        guard let i = data.flats.firstIndex(where: { $0.id == flatID }) else { return }
        data.flats[i].rooms.removeAll { $0.id == roomID }
        save()
    }

    // MARK: Example

    func loadSample() {
        data = AppData(flats: [SampleData.flat(now: now)])
        isSample = true
    }

    func endSample() {
        isSample = false
        if let fileURL, let raw = try? Data(contentsOf: fileURL) {
            data = AppData.decode(raw)
        } else {
            data = AppData()
        }
    }
}
