import AVFoundation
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
        recoverRecordings()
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
        if let rec = meeting(id)?.recording {
            try? FileManager.default.removeItem(at: Store.recordingURL(rec.fileName))
            if let old = rec.replacesFileName { try? FileManager.default.removeItem(at: Store.recordingURL(old)) }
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

    /// "Aufnahme-Jahreshauptversammlung-13-03-2026-190212.caf". The time makes every recording a new file, so a
    /// new recording never overwrites the previous one before it has been stopped properly.
    static func newRecordingFileName(for m: Meeting, now: Date) -> String {
        let name = GermanFormat.fileSafe(m.kind.title) + "-" + GermanFormat.fileSafe(GermanFormat.shortDate(m.date))
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: now)
        return String(format: "Aufnahme-%@-%02d%02d%02d.caf", name, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// Seconds of audio readable from the file; nil when it is missing or unreadable.
    static func audioDuration(_ url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let d = Double(file.length) / file.processingFormat.sampleRate
        return d > 0 ? d : nil
    }

    /// At launch: recordings the app was closed during (crash, empty battery, swiped away) are recovered up to the
    /// last readable moment and marked "Aufnahme wiederhergestellt".
    private func recoverRecordings() {
        var recovered: [String] = []
        var changed = false
        for i in data.meetings.indices {
            guard let rec = data.meetings[i].recording, rec.isUnfinished else { continue }
            let length = Store.audioDuration(Store.recordingURL(rec.fileName))
            guard RecordingRecovery.recover(&data.meetings[i], fileDuration: length) else { continue }
            changed = true
            if data.meetings[i].recording != nil {
                recovered.append("\(data.meetings[i].kind.title) vom \(GermanFormat.shortDate(data.meetings[i].date))")
                if let old = rec.replacesFileName {
                    try? FileManager.default.removeItem(at: Store.recordingURL(old))
                    data.meetings[i].recording?.replacesFileName = nil
                }
            }
        }
        guard changed else { return }
        saveNow()
        if !recovered.isEmpty && loadProblem == nil {
            loadProblem = "Aufnahme wiederhergestellt: Die App wurde während der Aufnahme beendet (\(recovered.joined(separator: ", "))). "
                + "Die Aufnahme bis zu diesem Moment ist gesichert; Sie können daraus wie gewohnt die Abschrift erstellen."
        }
    }

    /// DSGVO: once the protocol is done, the audio is not needed any more. Transcript and protocol stay.
    func deleteAudio(of meetingID: UUID) {
        guard let rec = meeting(meetingID)?.recording else { return }
        try? FileManager.default.removeItem(at: Store.recordingURL(rec.fileName))
        if let old = rec.replacesFileName { try? FileManager.default.removeItem(at: Store.recordingURL(old)) }
        edit(meetingID, immediately: true) { m in
            m.recording?.audioDeleted = true
            m.recording?.replacesFileName = nil
            if m.recording?.duration == nil { m.recording?.duration = 0 }
        }
    }
}
