import Foundation
import Observation
import VereinsprotokollCore

@MainActor
@Observable
final class Store {
    var data: AppData
    /// Shown once as an alert when the stored file could not be read.
    var loadProblem: String?
    /// Shown as an alert when saving failed.
    var saveProblem: String?
    /// Screenshot scenes: fixed time and a recording screen that only pretends.
    let fixedNow: Date?
    var demoRecording: (elapsed: Double, index: Int)?

    @ObservationIgnored private let fileStore: MeetingStore?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    var now: Date { fixedNow ?? Date() }
    var settings: AppSettings {
        get { data.settings }
        set { data.settings = newValue; scheduleSave() }
    }

    init() {
        fixedNow = nil
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let store = MeetingStore(fileURL: support.appendingPathComponent("vereinsprotokoll.json"), backupDirectory: documents)
        fileStore = store
        let loaded = store.load()
        data = loaded.data
        switch loaded.outcome {
        case .damaged(let backup):
            loadProblem = "Die gespeicherten Versammlungen konnten nicht gelesen werden. Eine Kopie der Datei liegt in der "
                + "Dateien-App unter „Auf meinem iPhone › Vereinsprotokoll“ als \(backup.lastPathComponent). "
                + "Die App beginnt leer."
        case .damagedNotMoved:
            loadProblem = "Die gespeicherten Versammlungen konnten nicht gelesen werden, und die Datei ließ sich nicht "
                + "beiseitelegen. Damit nichts überschrieben wird, speichert die App vorerst nicht."
        case .empty, .loaded:
            break
        }
        Store.prepareRecordingsFolder()
    }

    /// Memory-only store for screenshots.
    init(memory: AppData, fixedNow: Date) {
        data = memory
        self.fixedNow = fixedNow
        fileStore = nil
    }

    // MARK: Saving

    /// Saves a moment later, so typing does not write the file on every key.
    func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let fileStore else { return }
        do {
            try fileStore.save(data)
        } catch MeetingStore.SaveError.blocked {
            saveProblem = "Nicht gespeichert: Die alte Datei konnte nicht gelesen werden und wird nicht überschrieben."
        } catch {
            saveProblem = "Speichern hat nicht geklappt (\(error.localizedDescription)). "
                + "Die letzte Änderung ist nur bis zum Schließen der App vorhanden."
        }
    }

    // MARK: Meetings

    func meeting(_ id: UUID) -> Meeting? { data.meetings.first { $0.id == id } }

    func update(_ meeting: Meeting, immediately: Bool = false) {
        guard let i = data.meetings.firstIndex(where: { $0.id == meeting.id }) else { return }
        data.meetings[i] = meeting
        if immediately { saveNow() } else { scheduleSave() }
    }

    /// Changes one meeting in place.
    func edit(_ id: UUID, immediately: Bool = false, _ change: (inout Meeting) -> Void) {
        guard let i = data.meetings.firstIndex(where: { $0.id == id }) else { return }
        change(&data.meetings[i])
        if immediately { saveNow() } else { scheduleSave() }
    }

    @discardableResult
    func addMeeting(kind: MeetingKind, date: Date, beginn: ClockTime?, withTemplate: Bool) -> UUID {
        var m = data.settings.newMeeting(kind: kind, date: date, now: now)
        m.beginn = beginn
        if withTemplate { m.agenda = AgendaTemplate.items(for: kind) }
        data.meetings.append(m)
        saveNow()
        return m.id
    }

    func deleteMeeting(_ id: UUID) {
        if let file = meeting(id)?.recording?.fileName {
            try? FileManager.default.removeItem(at: Store.recordingURL(file))
        }
        data.meetings.removeAll { $0.id == id }
        saveNow()
    }

    // MARK: Recordings

    /// Documents/Aufnahmen. Excluded from iCloud and computer backups: the audio stays on this device.
    static var recordingsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Aufnahmen", isDirectory: true)
    }

    static func recordingURL(_ fileName: String) -> URL { recordingsFolder.appendingPathComponent(fileName) }

    static func prepareRecordingsFolder() {
        var url = recordingsFolder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// "Aufnahme-Jahreshauptversammlung-13-03-2026-6F1D.m4a"
    static func newRecordingFileName(for m: Meeting) -> String {
        let name = GermanFormat.fileSafe(m.kind.title) + "-" + GermanFormat.fileSafe(GermanFormat.shortDate(m.date))
        return "Aufnahme-\(name)-\(m.id.uuidString.prefix(4)).m4a"
    }
}
