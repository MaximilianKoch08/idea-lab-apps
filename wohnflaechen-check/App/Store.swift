import Foundation
import Observation
import WohnflaecheCore

@MainActor
@Observable
final class Store {
    var data: AppData
    /// "Beispiel ansehen": the sample flat in memory only; nothing is saved.
    private(set) var isSample = false
    /// Set when the stored file could not be read; shown once as an alert, then cleared.
    var loadProblem: String? = nil
    /// Set when saving failed; shown as an alert, then cleared.
    var saveProblem: String? = nil
    /// True when a damaged file could not be moved aside: then nothing is written, so it is not overwritten.
    private var savingBlocked = false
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
        let loaded = Store.load(from: url)
        data = loaded.data
        loadProblem = loaded.problem
        savingBlocked = loaded.blockSaving
    }

    /// Memory-only store (screenshots).
    init(memory: AppData, fixedNow: Date) {
        data = memory
        self.fixedNow = fixedNow
        fileURL = nil
    }

    /// Reads the file. A file that exists but cannot be read is moved aside (never overwritten) and reported.
    private static func load(from url: URL) -> (data: AppData, problem: String?, blockSaving: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (AppData(), nil, false) }
        do {
            let raw = try Data(contentsOf: url)
            let decoded = try AppData.decode(raw)
            return (decoded, nil, false)
        } catch {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = "wohnflaeche-damaged-\(formatter.string(from: Date())).json"
            let target = url.deletingLastPathComponent().appendingPathComponent(name)
            do {
                try FileManager.default.moveItem(at: url, to: target)
                return (AppData(), "Deine gespeicherten Wohnungen konnten nicht gelesen werden. "
                    + "Eine Kopie liegt als \(name) im App-Ordner.", false)
            } catch {
                return (AppData(), "Deine gespeicherten Wohnungen konnten nicht gelesen werden, und die Datei ließ "
                    + "sich nicht beiseitelegen. Damit sie nicht überschrieben wird, speichert die App vorerst nichts.", true)
            }
        }
    }

    func save() {
        guard let fileURL, !isSample else { return }
        guard !savingBlocked else {
            saveProblem = "Nicht gespeichert: Die alte Datei konnte nicht gelesen werden und wird nicht überschrieben."
            return
        }
        do {
            try data.encoded().write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            saveProblem = "Speichern hat nicht geklappt (\(error.localizedDescription)). "
                + "Die letzte Änderung ist nur bis zum Schließen der App da."
        }
    }

    // MARK: Flats

    func flat(_ id: UUID) -> Flat? { data.flats.first { $0.id == id } }

    @discardableResult
    func addFlat(name: String, address: String = "", contractArea: Double?, coldRent: Double? = nil,
                 method: AreaMethod = .woflv) -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let flat = Flat(name: trimmed.isEmpty ? "Meine Wohnung" : trimmed, address: address,
                        contractArea: contractArea, coldRent: coldRent, method: method, createdAt: now)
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
        guard let fileURL else {
            data = AppData()
            return
        }
        let loaded = Store.load(from: fileURL)
        data = loaded.data
        if let problem = loaded.problem { loadProblem = problem }
        savingBlocked = savingBlocked || loaded.blockSaving
    }
}
