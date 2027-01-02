import UIKit
import Foundation
import Observation
import WidgetKit
import FaecherCore

/// "Turn to page 4", counted from 1.
struct PageRequest: Equatable { let note: UUID; let page: Int }

@MainActor
@Observable
final class Store {
    var data: AppData
    /// The conversation whose question is being answered: progress and "Abbrechen" show only there.
    private(set) var askingChat: UUID?
    var isAsking: Bool { askingChat != nil }
    /// In the chat over all subjects, begun on the start page.
    var isAskingEverything: Bool { askingChat != nil && askingChat == currentChat(for: Subject.everything.id) }
    /// The conversation picked for a subject (or `Subject.everything`). Without a pick it is the latest one.
    private var pickedChat: [UUID: UUID] = [:]
    @ObservationIgnored private var replyTask: Task<TutorReply, Never>?
    /// iOS ended the time in the background before the answer came.
    @ObservationIgnored private var ranOut = false
    var importMessage: String?
    /// The last try to load this calendar went wrong.
    var failedImports: Set<CalendarFeed> = []
    var isImporting = false
    /// "Beispiel ansehen": sample data in memory only. Nothing is saved, fetched, scheduled or shown in the widget.
    private(set) var isSample = false
    /// Set when the widget asks to open a deadline (faecher://termin/<id>); the Termine tab opens it.
    var requestedDeadline: UUID?
    /// Last automatic refresh attempt in this session (not saved): a failure waits before the next try.
    private var lastAutoRefreshAttempt: Date?
    /// False while the saved file exists but cannot be read yet (phone locked right after a restart, or a
    /// background launch before the first unlock). Until it is read, nothing is saved, published or rescheduled,
    /// so an empty stand-in can never overwrite the student's data, widget or reminders.
    private(set) var isLoaded = true
    /// The saved file was written by a newer version of the app (`AppData.schemaVersion`). It is shown, but nothing
    /// is saved, published, rescheduled or refreshed, so this build can't overwrite what it doesn't understand.
    private(set) var isReadOnly = false
    /// Set when the saved file could not be read as app data. Shown once as an alert on the root view.
    var loadProblem: String?

    /// Who answers: Apple's on-device model by default wherever it can run (Max, 21 Dec), otherwise the notes
    /// search, and the chat says why (`AnswerMode`, core). With an own API key a strong model comes first.
    var answerMode: AnswerMode {
        AnswerMode.resolve(wantsModel: data.answersWithAppleModel, availability: AppleModel.availability, access: aiAccess,
                           cloud: fixedNow == nil ? cloud.model : nil, cloudUsedUp: cloud.spending.isUsedUp(limit: cloud.limit, now: Date()))
    }
    /// The strong model, its limit and what it cost (`CloudAccess.swift`).
    var cloud = CloudChoice.load()
    /// What the strong model is doing for the answer: "Liest Blatt 4, S. 2".
    var answerStep: String?
    /// Launch phase (`AccessPolicy.current`): always open, nothing counted, no price anywhere in the app.
    var aiAccess: AccessPolicy.AIAccess {
        AccessPolicy.current.onDeviceAccess(pass: pass, allowance: data.allowance, now: now)
    }
    /// The school-year pass from StoreKit. Always nil until the pass phase: StoreKit comes with that update
    /// (`Transaction.currentEntitlements` → `SchoolYearPass.from(purchases:)`; checklist in the release pack).
    var pass: SchoolYearPass? { nil }
    func tutor(previousQuestion: String?) -> SubjectTutor {
        if answerMode.usesModel {
            var diagnose: (@Sendable (ModelDiagnosis) -> Void)?
            #if DEBUG
            // Sample data in the screenshot scenes only, never a student's own notes.
            if fixedNow != nil { diagnose = { ModelLog.write($0.report) } }
            #endif
            if let model = AppleModel.tutor(previousQuestion: previousQuestion, diagnose: diagnose) { return model }
        }
        return NotesSearchTutor(previousQuestion: previousQuestion, isAlone: true)
    }
    /// A model answers: the chat shows "Antwort wird geschrieben …" with "Abbrechen".
    var usesModel: Bool { answerMode.usesModel }
    let schedule = Schedule()
    /// Strokes and PDFs of the notebooks.
    let ink: InkStore
    /// Observed: a search shows that pages are still being read.
    var readingTask: Task<Void, Never>?
    @ObservationIgnored var idleReading: Task<Void, Never>?
    @ObservationIgnored var asksStrongReader = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// Open notebooks: a stroke can be on the canvas for a moment before it is here.
    @ObservationIgnored let openCanvases = NSHashTable<NotebookSession>.weakObjects()
    /// When the oldest change that is not on disk was made. nil: everything is saved.
    @ObservationIgnored private var unsavedSince: Date?
    /// `data` differs from the file (strokes have their own marks in `ink`).
    @ObservationIgnored var dataChanged = false
    @ObservationIgnored private var saidSavingFails = false
    /// Counts changes, to know whether something came while a save was on its way.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var isWriting = false
    /// What widget and reminders heard last.
    @ObservationIgnored private var toldAbout: (deadlines: [Deadline], subjects: [Subject])?
    /// Notebooks whose searchable text is behind their pages: put together once per save, not per key.
    @ObservationIgnored var textsBehind: Set<UUID> = []
    /// What is being fetched from Moodle right now, and what came of the last round (`MoodleAccess.swift`).
    var moodleProgress: MoodleSync.Progress?
    var moodleMessage: String?
    var isFindingCourses = false
    /// The Moodle sheet, opened from several places.
    var showsMoodle = false
    /// A model is being asked about courses the app does not recognise.
    var isSuggesting = false
    /// Files that are open right now: a new version from Moodle never takes the page away.
    @ObservationIgnored var filesOnDesk: Set<UUID> = []
    /// Courses were chosen while others were being loaded.
    @ObservationIgnored var moodleAgain = false
    @ObservationIgnored var moodleTask: Task<Void, Never>?
    @ObservationIgnored var lastMoodleAttempt: Date?
    @ObservationIgnored var lastMoodleByHand: Date?
    /// Many files in a row: saved together every few seconds instead of after each.
    @ObservationIgnored var isAddingMany = false
    /// "12 neue Dateien" on the overview leads to the files of this subject.
    var requestedFiles: UUID?
    /// A cancelled lesson was tapped on the overview: the plan shows this day.
    var requestedDay: Date?
    /// Open typed notes: writes down what was typed in them (`NoteEditor`).
    @ObservationIgnored var editors: [UUID: () -> Void] = [:]
    /// Counts changes to a note from outside of its editor, which then has to show them.
    var outsideEdits: [UUID: Int] = [:]
    /// The file on the screen. Opened from the root view, so it stays open when an iPad window changes its size.
    var openNote: Note?
    /// What opens next to it right away (iPad).
    var openBeside: DeskItem?
    /// An open notebook should turn to this page.
    var turnTo: PageRequest?
    /// The page on the screen of each opened notebook, from 1: what the assistant beside it is asked about.
    var shownPages: [UUID: Int] = [:]
    private let fileURL: URL?
    var isSaved: Bool { unsavedSince == nil && !dataChanged }
    /// False for the example, a read-only file and before the file was read: then nothing goes to the disk.
    var canPersist: Bool { fileURL != nil && !isSample && isLoaded && !isReadOnly }
    /// When set, the app shows this fixed moment (screenshots).
    let fixedNow: Date?

    var now: Date { fixedNow ?? Date() }

    init(sample: Bool = false, fixedNow: Date? = nil) {
        self.fixedNow = fixedNow
        if sample {
            data = SampleData.make(now: fixedNow ?? Date())
            fileURL = nil
            ink = InkStore(root: nil)
            installSampleInk()
            return
        }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("faecher.json")
        fileURL = url
        ink = InkStore(root: dir)
        data = AppData()
        reloadIfNeeded(force: true)
    }

    /// Reads the saved file. A missing file means a fresh start; a file that exists but cannot be read
    /// (data protection while locked) keeps `isLoaded` false and is tried again on unlock and on foreground.
    func reloadIfNeeded(force: Bool = false) {
        guard let fileURL, !isSample, force || !isLoaded else { return }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            data = AppData()
            isLoaded = true
            isReadOnly = false
        } else if let raw = try? Data(contentsOf: fileURL) {
            if case let .newer(decoded, _)? = try? AppData.open(raw) {
                // From a newer version of the app: show it, never save over it (no rewrite, no widget either).
                data = decoded
                isLoaded = true
                isReadOnly = true
                loadProblem = "Deine Daten wurden mit einer neueren Version der App gespeichert. Du kannst sie ansehen, aber diese Version speichert nichts, damit nichts verloren geht. Aktualisiere die App, dann geht alles wieder."
                return
            } else if let decoded = try? AppData.decode(raw) {
                data = decoded
                isLoaded = true
                isReadOnly = false
                // Older builds wrote with complete protection; rewrite once so background runs can read it.
                try? raw.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else {
                // Damaged or from a newer build: keep a copy before anything can be saved over it.
                let copyName = AppData.unreadableCopyName(at: Date())
                let copyURL = fileURL.deletingLastPathComponent().appendingPathComponent(copyName)
                do {
                    try raw.write(to: copyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    data = AppData()
                    isLoaded = true
                    loadProblem = "Deine gespeicherten Daten ließen sich nicht lesen. Eine Kopie liegt in der App als „\(copyName)“. Die App startet leer."
                } catch {
                    // Without a copy nothing may be saved: stay unloaded (no save, widget or reminders).
                    data = AppData()
                    isLoaded = false
                    if loadProblem == nil {
                        loadProblem = "Deine gespeicherten Daten ließen sich nicht lesen, und es konnte keine Kopie angelegt werden. Bis das klappt, wird nichts gespeichert."
                    }
                    return
                }
            }
        } else {
            isLoaded = false
            return
        }
        publishWidgetSnapshot()
    }

    /// Writes what the home-screen widget shows into the shared App Group container.
    /// Without the container (unsigned build, App Group not enabled) the widget says "open the app once".
    func publishWidgetSnapshot() {
        guard fileURL != nil, !isSample, isLoaded, !isReadOnly,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroup)
        else { return }
        let snapshot = WidgetSnapshot.make(from: data, now: now, schedule: schedule)
        let url = dir.appendingPathComponent(WidgetSnapshot.fileName)
        if let old = try? Data(contentsOf: url), let previous = WidgetSnapshot.decode(old),
           previous.items == snapshot.items, previous.hasSubjects == snapshot.hasSubjects,
           previous.hasAnyDeadline == snapshot.hasAnyDeadline {
            return
        }
        // Readable while the phone is locked, so the widget can refresh then.
        try? snapshot.encoded().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// While writing or typing: one save shortly after the last change instead of one per stroke, and at the latest
    /// four seconds after the first one, however fast the strokes come.
    func saveSoon() {
        changes += 1
        let since = unsavedSince ?? Date()
        unsavedSince = since
        scheduleSave(after: Date().timeIntervalSince(since) > 4 ? 0 : 1)
    }

    private func scheduleSave(after seconds: Double) {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            self?.saveBeside()
        }
    }

    /// The usual way while somebody writes: everything slow (putting the notebooks' text together, encoding, the disk)
    /// happens beside the main thread. What changes meanwhile is saved with the next round.
    private func saveBeside() {
        guard canPersist, let fileURL else { saveNow(); return }
        guard !isWriting else { scheduleSave(after: 0.5); return }
        saveTask = nil
        isWriting = true
        let strokes = ink.pending(), snapshot = dataChanged ? data : nil, behind = textsBehind, before = changes
        let disk = ink.disk, turn = disk.turn()
        Task { @MainActor in
            let (done, ok, read) = await Task.detached(priority: .utility) { () -> ([InkStore.Pending], Bool, [Note]) in
                // Strokes first, then the file that says which pages exist.
                var (done, ok) = InkStore.write(strokes, disk)
                guard var data = snapshot else { return (done, ok, []) }
                var read: [Note] = []
                for i in data.notes.indices where behind.contains(data.notes[i].id) {
                    data.notes[i].syncNotebookText()
                    read.append(data.notes[i])
                }
                let encoded = data.encoded()
                if encoded.isEmpty || (try? disk.write(encoded, to: fileURL, turn: turn)) == nil { ok = false }
                return (done, ok, read)
            }.value
            isWriting = false
            ink.written(done)
            for n in read {
                guard let i = data.notes.firstIndex(where: { $0.id == n.id }), data.notes[i].notebook == n.notebook else { continue }
                data.notes[i].body = n.body
                data.notes[i].pageCount = n.pageCount
                data.notes[i].pageStarts = n.pageStarts
                textsBehind.remove(n.id)
            }
            guard ok else { savingFailed(); return }
            saidSavingFails = false
            guard changes == before else { scheduleSave(after: 1); return }
            unsavedSince = nil
            if snapshot != nil { dataChanged = false }
            tellOthers()
        }
    }

    /// Widget and reminders only care about deadlines and subjects, not about every page that is written.
    private func tellOthers() {
        guard toldAbout?.deadlines != data.deadlines || toldAbout?.subjects != data.subjects else { return }
        toldAbout = (data.deadlines, data.subjects)
        publishWidgetSnapshot()
        let snapshot = data, at = now
        Task { await Reminders.reschedule(snapshot, now: at) }
    }

    /// The app goes to the background or a page is closed: don't wait.
    func savePending() {
        openCanvases.allObjects.forEach { $0.flush() }
        if unsavedSince != nil { saveNow() }
    }

    /// Strokes first, then the file that says which pages exist. What fails stays marked and is tried again every
    /// few seconds and at every occasion, until it works.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        syncNotebookTexts()
        let strokes = ink.flush(persist: canPersist)
        let rest = dataChanged ? save() : true
        if strokes, rest {
            unsavedSince = nil
            saidSavingFails = false
        } else {
            savingFailed()
        }
    }

    private func savingFailed() {
        unsavedSince = unsavedSince ?? Date()
        if !saidSavingFails {
            saidSavingFails = true
            loadProblem = "Deine letzten Änderungen ließen sich nicht speichern. Ist der Speicher voll? Schaff etwas Platz und lass die App offen: Sie versucht es alle paar Sekunden wieder."
        }
        scheduleSave(after: 5)
    }

    @discardableResult
    func save() -> Bool {
        guard let fileURL, !isSample, isLoaded, !isReadOnly else { return true }
        dataChanged = true
        changes += 1
        let encoded = data.encoded()
        do {
            guard !encoded.isEmpty else { throw CocoaError(.coderInvalidValue) }
            try ink.disk.write(encoded, to: fileURL, turn: ink.disk.turn())
        } catch {
            savingFailed()
            return false
        }
        dataChanged = false
        tellOthers()
        return true
    }

    /// Asked the first time the student has a real deadline (saved or imported), not on first launch.
    func askForRemindersIfNeeded() {
        guard fixedNow == nil, !isSample, isLoaded, !isReadOnly, !data.deadlines.isEmpty else { return }
        let snapshot = data, at = now
        Task {
            await Reminders.requestPermission()
            await Reminders.reschedule(snapshot, now: at)
        }
    }

    // MARK: Subjects

    func addSubject(name: String, aliases: [String]) {
        let used = Set(data.subjects.map(\.colorIndex))
        let color = (0..<Palette.subject.count).first { !used.contains($0) } ?? data.subjects.count % Palette.subject.count
        data.subjects.append(Subject(name: name.trimmingCharacters(in: .whitespaces), colorIndex: color, aliases: aliases))
        data.matchLessons()
        save()
    }

    /// Rename a subject or change the names it goes by in Moodle / WebUntis. Unassigned imports that now match are picked up on the next import.
    func updateSubject(_ id: UUID, name: String, aliases: [String]) {
        guard let i = data.subjects.firstIndex(where: { $0.id == id }) else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty, n != data.subjects[i].name {
            // A short code made from the old name follows the new one; one typed by hand stays.
            if data.subjects[i].short == Subject.makeShort(data.subjects[i].name) { data.subjects[i].short = Subject.makeShort(n) }
            data.subjects[i].name = n
        }
        data.subjects[i].aliases = aliases
        data.matchLessons()
        save()
    }

    func removeSubject(_ id: UUID) {
        let files = (data.notes + data.trash.map(\.note)).filter { $0.subjectID == id && $0.hasFiles }.map(\.id)
        data.removeSubject(id)
        save()
        for n in files { ink.removeFolder(n, persist: canPersist) }
    }

    func loadSample() {
        var sample = SampleData.make(now: now)
        sample.calendarURL = nil
        sample.answersWithAppleModel = data.answersWithAppleModel
        saveNow()
        guard unsavedSince == nil else { return }   // strokes that are not on disk yet would be gone
        data = sample
        isSample = true
        ink.forgetMemory()
        installSampleInk()
    }

    /// Leaves the example and goes back to what is saved on the device (normally: nothing yet).
    func endSample() {
        ink.forgetMemory()
        textsBehind = []
        dataChanged = false
        openNote = nil
        isSample = false
        importMessage = nil
        reloadIfNeeded(force: true)
    }

    // MARK: Deadlines

    func upsert(_ d: Deadline) {
        if let i = data.deadlines.firstIndex(where: { $0.id == d.id }) { data.deadlines[i] = d } else { data.deadlines.append(d) }
        save()
        askForRemindersIfNeeded()
    }

    func toggleDone(_ id: UUID) {
        guard let i = data.deadlines.firstIndex(where: { $0.id == id }) else { return }
        data.deadlines[i].done.toggle()
        save()
    }

    /// Ticked off on the overview a moment ago, where the row then disappears: offered for undo.
    private(set) var tickedOff: Deadline?

    func tickOffFromOverview(_ d: Deadline) {
        setDone(d.id, true)
        tickedOff = d
    }

    func undoTickOff() {
        if let d = tickedOff { setDone(d.id, false) }
        tickedOff = nil
    }

    func dismissTickOff(_ id: UUID) {
        if tickedOff?.id == id { tickedOff = nil }
    }

    func setDone(_ id: UUID, _ done: Bool) {
        guard let i = data.deadlines.firstIndex(where: { $0.id == id }), data.deadlines[i].done != done else { return }
        data.deadlines[i].done = done
        save()
    }

    func deleteDeadline(_ id: UUID) {
        data.deadlines.removeAll { $0.id == id }
        save()
    }

    func deadlines(for subject: UUID) -> [Deadline] {
        subject == Subject.everything.id ? data.deadlines : data.deadlines.filter { $0.subjectID == subject }
    }

    /// Puts an unmatched import into a subject. With `remember`, its course name becomes an alias of the subject
    /// and other open imports from the same course follow. Returns how many others were assigned too.
    @discardableResult
    func assign(_ id: UUID, to subjectID: UUID?, remember: Bool) -> Int {
        let others = data.assign(id, to: subjectID, rememberCourse: remember)
        save()
        return others
    }

    // MARK: Grades

    func upsert(_ g: Grade) {
        guard data.upsertGrade(g) else { return }
        save()
    }

    func deleteGrade(_ id: UUID) {
        data.removeGrade(id)
        save()
    }

    /// How Klausuren weigh against mündlich and sonstige in the subject's Halbjahr average.
    func setWeighting(_ subjectID: UUID, _ weighting: GradeWeighting) {
        guard let i = data.subjects.firstIndex(where: { $0.id == subjectID }) else { return }
        data.subjects[i].writtenWeight = weighting.writtenShare
        save()
    }

    /// The Land only renames the Halbjahre; grades keep their stored slot.
    func setBundesland(_ land: Bundesland?) {
        data.bundesland = land
        save()
    }

    // MARK: Notes

    /// `edited`: the student changed it just now.
    func upsert(_ note: Note, edited: Bool = false) {
        var n = note
        if edited { n.editedAt = now }
        if let i = data.notes.firstIndex(where: { $0.id == n.id }) { data.notes[i] = n } else { data.notes.append(n) }
        if isAddingMany { dataChanged = true; saveSoon() } else { save() }
    }

    /// Into "Zuletzt gelöscht", where it stays for 30 days with all its files.
    func deleteNote(_ id: UUID) {
        guard !isReadOnly else { return }
        saveNow()
        data.trashNote(id, at: now)
        save()
    }

    func restoreNote(_ id: UUID) {
        guard !isReadOnly else { return }
        data.restoreNote(id)
        save()
    }

    /// For good: one file, or with nil everything in "Zuletzt gelöscht" that is older than 30 days.
    func deleteForGood(_ id: UUID? = nil) {
        guard !isReadOnly, isLoaded, !data.trash.isEmpty else { return }
        var gone = data.emptyOldTrash(now: now)
        if let id, data.trash.contains(where: { $0.id == id }) {
            data.trash.removeAll { $0.id == id }
            gone.append(id)
        }
        guard !gone.isEmpty, save() else { return }
        for id in gone {
            ink.removeFolder(id, persist: canPersist)
            UserDefaults.standard.removeObject(forKey: NotebookView.lastPageKey(id))
        }
    }

    /// Opens a file, a notebook at the page (from 1) that was searched for.
    func open(_ n: Note, page: Int? = nil, beside: DeskItem? = nil) {
        rememberPage(page, of: n)
        openBeside = beside
        openNote = n
    }

    func rememberPage(_ page: Int?, of n: Note) {
        guard let page, let pages = note(n.id)?.notebook?.pages, pages.indices.contains(page - 1) else { return }
        NotebookView.asked[n.id] = pages[page - 1].id
    }

    func setReadByAssistant(_ id: UUID, _ on: Bool) {
        guard !isReadOnly, let i = data.notes.firstIndex(where: { $0.id == id }) else { return }
        data.notes[i].readByAssistant = on ? nil : false
        save()
    }

    func move(_ id: UUID, to subject: UUID) {
        guard !isReadOnly, let i = data.notes.firstIndex(where: { $0.id == id }), data.subject(subject) != nil else { return }
        data.notes[i].subjectID = subject
        save()
    }

    func notes(for subject: UUID) -> [Note] {
        data.notes.filter { subject == Subject.everything.id || $0.subjectID == subject }.sorted { $0.lastTouched > $1.lastTouched }
    }

    // MARK: Questions

    /// A subject, or "alle Fächer".
    func chatSubject(_ id: UUID) -> Subject? { id == Subject.everything.id ? .everything : data.subject(id) }

    func conversations(for subject: UUID) -> [Conversation] { Chats.conversations(of: subject, in: data.messages) }

    /// The conversation on the screen: picked, or the latest one. Beside an open file it is the latest about that file; the
    /// chat of the subject leaves those out.
    func currentChat(for subject: UUID, file: UUID? = nil) -> UUID {
        pickedChat[file ?? subject] ?? conversations(for: subject).first { $0.file == file }?.id ?? file ?? subject
    }

    func openChat(_ id: UUID, for subject: UUID, file: UUID? = nil) { pickedChat[file ?? subject] = id }

    /// Nothing is stored before the first question.
    func newChat(for subject: UUID, file: UUID? = nil) { pickedChat[file ?? subject] = UUID() }

    func deleteConversation(_ id: UUID, for subject: UUID) {
        guard !isReadOnly else { return }
        data.removeConversation(id, of: subject)
        if askingChat == id { cancelAsking() }
        for (place, chat) in pickedChat where chat == id { pickedChat[place] = nil }
        save()
    }

    /// The messages of the conversation on the screen.
    func messages(for subject: UUID, file: UUID? = nil) -> [ChatMessage] {
        let chat = currentChat(for: subject, file: file)
        return data.messages.filter { $0.subjectID == subject && Chats.id(of: $0) == chat }.sorted { $0.at < $1.at }
    }

    /// How far the assistant beside an open file may look.
    enum Reach: String, CaseIterable { case file, subject, everything }

    /// Returns false when the student cancelled: the question is taken out of the chat again and the chat puts
    /// it back into the input field. `only`: one file, or in the chat over everything one subject. `file`: the open one.
    @discardableResult
    func ask(_ question: String, subject: Subject, only: UUID? = nil, file: UUID? = nil, reach: Reach = .subject) async -> Bool {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !isAsking else { return true }
        let access = aiAccess
        let history = messages(for: subject.id, file: file), previous = FollowUp.context(for: q, in: history, now: now), strong = strongModel
        let chat = currentChat(for: subject.id, file: file)
        pickedChat[file ?? subject.id] = chat
        let asked = ChatMessage(subjectID: subject.id, chat: chat, file: file, role: .student, text: q, at: now)
        data.messages.append(asked)
        askingChat = chat
        let tutor = self.tutor(previousQuestion: previous), at = now
        let task = Task { @MainActor in
            // What was just written in a notebook counts too: read it first. Dates don't need it.
            if let lessons = LessonQuestion.answer(q, in: data, now: at) { return lessons }
            let asksDate = DateQuestion(q, after: previous, subjects: data.subjects), isDate = asksDate.isAsked
            if !isDate { await finishReading(atMost: .seconds(6)) }
            // Beside an open file the others may be from all subjects.
            let place = file != nil && reach == .everything ? Subject.everything : subject
            let all = notes(for: place.id), dates = deadlines(for: place.id)
            let files = all.filter { only == nil || subject.isEverything ? $0.isReadByAssistant : $0.id == only }
            // "Nur diese Datei", and it can't be read: then there is nothing to answer from, and nothing else is used.
            if let file, reach == .file, !isDate, !files.contains(where: { $0.id == file }) {
                return TutorReply(text: note(file)?.isReadByAssistant == false ? "Diese Datei ist für den Assistenten gesperrt, und andere soll er nicht nehmen. Gib sie frei oder erlaub unten weitere Dateien."
                                    : "In dieser Datei steht noch nichts, und andere soll ich nicht nehmen. Erlaub unten weitere Dateien, dann suche ich dort.", sources: [])
            }
            let open = file.flatMap { id in files.contains { $0.id == id } ? OpenFile(note: id, page: shownPages[id], isAlone: reach == .file) : nil }
            if let strong, !isDate {
                func mine(_ id: UUID?) -> Bool { !subject.isEverything || only == nil || id == only }
                let allowed = files.filter { mine($0.subjectID) && (open?.isAlone != true || $0.id == file) }
                return await strongTutor(strong, history: history, subjects: data.subjects.filter { mine($0.id) }, isEverythingAllowed: all.allSatisfy(\.isReadByAssistant), open: open,
                                         timetable: Timetable.words(data, from: at, subject: place.isEverything ? only : subject.id))
                    .reply(to: q, subject: place, notes: allowed, deadlines: dates.filter { mine($0.subjectID) }, now: at)
            }
            if let open, !isDate {
                var reply = await OpenFile.reply(to: q, open: open, tutor: tutor, subject: place, notes: files, now: at)
                if reply.sources.isEmpty, asksDate.couldMean(dates) { return asksDate.answer(about: [subject], deadlines: dates, now: at) }
                reply.explainGaps(unread: files.reduce(0) { $0 + ($1.notebook?.pagesToRead.count ?? 0) }, allSwitchedOff: false, subject: place)
                return reply
            }
            var reply = place.isEverything
                ? await EverythingChat.reply(to: q, previousQuestion: previous, only: only.map { s in data.subjects.filter { $0.id == s } },
                                             tutor: tutor, subjects: data.subjects, notes: files, deadlines: dates, now: at)
                : await tutor.reply(to: q, subject: subject, notes: files, deadlines: dates, now: at)
            guard !isDate else { return reply }
            reply.explainGaps(unread: files.reduce(0) { $0 + ($1.notebook?.pagesToRead.count ?? 0) }, allSwitchedOff: files.isEmpty && !all.isEmpty,
                              subject: subject)
            return reply
        }
        replyTask = task
        ranOut = false
        // Leaving the app for a moment must not lose an answer that is on its way.
        let background = strong == nil ? UIBackgroundTaskIdentifier.invalid : UIApplication.shared.beginBackgroundTask { [weak self] in self?.ranOut = true; task.cancel() }
        let reply = await task.value
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        if reply.origin == .cloud { cloud.spending.countAnswer(now: Date()); cloud.save() }
        replyTask = nil
        askingChat = nil
        answerStep = nil
        // The model takes seconds: meanwhile the chat may have been deleted, the subject too, or the example opened.
        guard data.messages.contains(where: { $0.id == asked.id }) else { return true }
        if ranOut, task.isCancelled {
            data.messages.append(ChatMessage(subjectID: subject.id, chat: chat, file: file, role: .tutor, text: "Die App war zu lange im Hintergrund, deshalb ist die Antwort abgebrochen. Frag noch einmal.", at: Date(), origin: .notes))
            save()
            return true
        }
        if task.isCancelled {
            data.messages.removeAll { $0.id == asked.id }
            return false
        }
        data.messages.append(ChatMessage(subjectID: subject.id, chat: chat, file: file, role: .tutor, text: reply.text, sources: reply.sources,
                                         at: fixedNow ?? Date(), origin: reply.origin,
                                         quotes: reply.quotes.isEmpty ? nil : reply.quotes, read: reply.read,
                                         refs: reply.refs.isEmpty ? nil : reply.refs, model: reply.model, seen: reply.seen.isEmpty ? nil : reply.seen))
        // Pass phase only: a free AI answer is counted when the model wrote it (a fallback to the search is free).
        if reply.origin == .model { AccessPolicy.current.countFreeAnswer(&data.allowance, access: access, now: at) }
        save()
        return true
    }

    /// "Abbrechen" while an answer is being written.
    func cancelAsking() {
        replyTask?.cancel()
    }

    func setAnswersWithAppleModel(_ on: Bool) {
        data.answersWithAppleModel = on
        save()
    }

    // MARK: Feed

    var feed: [FeedItem] { FeedBuilder.build(data, now: now, since: data.lastSeenFeed) }

    func markFeedSeen() {
        data.lastSeenFeed = now
        save()
    }

    // MARK: Calendar import

    /// Fetches the saved link again on app start and when the app comes back, at most every 6 hours.
    /// Runs quietly: a failure shows nothing and simply tries again later.
    func refreshCalendarIfDue() async {
        guard fixedNow == nil, !isSample, isLoaded, !isReadOnly, !isImporting, AutoRefresh.isDue(hasLink: true, lastSuccess: nil, lastAttempt: lastAutoRefreshAttempt, now: now) else { return }
        let due = [CalendarFeed.first, .second].filter { feed in
            AutoRefresh.isDue(hasLink: calendarLink(feed) != nil, lastSuccess: lastImport(feed), lastAttempt: nil, now: now, interval: AutoRefresh.interval(timetable: feed == .second, now: now))
        }
        guard !due.isEmpty else { return }
        lastAutoRefreshAttempt = now
        for feed in due { await importCalendar(from: calendarLink(feed)!, feed: feed, quietly: true) }
    }

    /// Pulled down in the plan: now, both links.
    func refreshCalendars() async {
        guard !isSample, !isReadOnly, !isImporting else { return }
        for feed in [CalendarFeed.first, .second] {
            if let link = calendarLink(feed) { await importCalendar(from: link, feed: feed, quietly: true) }
        }
    }

    func lastImport(_ feed: CalendarFeed) -> Date? { feed == .second ? data.secondImport : data.lastImport }

    func calendarLink(_ feed: CalendarFeed) -> String? { feed == .second ? data.secondCalendarURL : data.calendarURL }

    /// Takes a link out again, and with it what came from it and is still to come.
    func removeCalendar(_ feed: CalendarFeed) {
        if feed == .second { (data.secondCalendarURL, data.secondImport) = (nil, nil) } else if feed == .first { (data.calendarURL, data.lastImport) = (nil, nil) }
        failedImports.remove(feed)
        data.calendarLessons.removeAll { $0.feed == feed }
        data.deadlines.removeAll { $0.source == .calendar && !$0.done && $0.due >= now && ($0.feed ?? .first) == feed }
        importMessage = nil
        save()
    }

    /// Reads an iCal link (Moodle "Kalender exportieren", WebUntis "iCal-Link") and merges it.
    func importCalendar(from link: String, feed: CalendarFeed = .first, quietly: Bool = false) async {
        var s = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("webcal://") { s = "https://" + s.dropFirst("webcal://".count) }
        guard let url = URL(string: s), url.scheme == "https" || url.scheme == "http" else {
            importMessage = "Das ist kein Link. Er beginnt mit https:// oder webcal://."
            return
        }
        isImporting = true
        defer { isImporting = false }
        func failed(_ why: String) {
            if calendarLink(feed) == s { failedImports.insert(feed) }
            if !quietly { importMessage = why }
        }
        do {
            let (body, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return failed("Der Server antwortet mit Fehler \(http.statusCode). Ist der Link noch gültig?")
            }
            let text = String(decoding: body, as: UTF8.self)
            // A login page answers too. The link that works stays until another one does.
            guard text.uppercased().contains("BEGIN:VCALENDAR") else { return failed("Hinter dem Link liegt kein Kalender, vielleicht eine Anmeldeseite. Kopier den iCal-Link noch einmal.") }
            // Cut off on the way: what is missing would look cancelled.
            guard ICSParser.isComplete(text) else { return failed("Der Kalender kam nicht ganz an. Versuch es gleich noch einmal.") }
            let isSame = calendarLink(feed) == s
            if feed == .second { data.secondCalendarURL = s } else { data.calendarURL = s }
            let at = now
            importText(text, quietly: quietly, feed: feed, compare: isSame, at: at)
            await Reminders.tell(data.cancellations(at: at, now: at, calendar: schedule.calendar), now: at, schedule: schedule)
        } catch {
            failed("Keine Verbindung zum Kalender. Bist du online?")
        }
    }

    /// A link brings its complete calendar each time, so what is missing from it was cancelled. A file adds to what is there.
    /// `compare`: from the same link as before, so a lesson that is missing now was cancelled.
    func importText(_ text: String, quietly: Bool = false, feed: CalendarFeed = .file, compare: Bool = false, at moment: Date? = nil) {
        let events = ICSParser.parse(text)
        guard !events.isEmpty || feed != .file else {
            importMessage = "In der Datei stehen keine Termine. Ist es wirklich ein iCal-Export (.ics)?"
            return
        }
        let at = moment ?? now
        let r = CalendarImporter().merge(events, into: &data.deadlines, subjects: data.subjects, now: at,
                                         removeMissing: feed != .file, feed: feed)
        data.matchMoodleDates(new: at)
        let lessons = CalendarImporter().timetable(in: events, subjects: data.subjects, names: data.lessonNames, now: now, feed: feed)
        data.takeLessons(lessons, from: feed, comparedAt: compare ? at : nil, calendar: schedule.calendar)
        if feed == .second { data.secondImport = now } else if feed == .first { data.lastImport = now }
        failedImports.remove(feed)
        save()
        askForRemindersIfNeeded()
        if quietly { return }
        var parts = ["\(r.added) neu", "\(r.updated) geändert"]
        if r.removed > 0 { parts.append("\(r.removed) entfernt, weil nicht mehr im Kalender") }
        if r.skippedPast > 0 { parts.append("\(r.skippedPast) vergangene übersprungen") }
        if !lessons.isEmpty { parts.append(lessons.count == 1 ? "1 Stunde im Stundenplan" : "\(lessons.count) Stunden im Stundenplan") }
        var msg = events.isEmpty ? "Verbunden. Im Kalender steht noch nichts." : parts.joined(separator: ", ") + "."
        let unmatched = data.moodle == nil ? r.unmatched : data.deadlines.filter { $0.source == .calendar && $0.subjectID == nil && !$0.done && ($0.feed ?? .first) == feed }.count
        if unmatched > 0 { msg += " \(unmatched) ohne Fach: tipp sie an, um ein Fach zu wählen." }
        let unknown = Set(lessons.filter { $0.subjectID == nil }.map(\.title)).count
        if unknown > 0 { msg += " \(unknown == 1 ? "Ein Fach im Stundenplan ist" : "\(unknown) Fächer im Stundenplan sind") noch nicht zugeordnet: tipp dort auf eine Stunde." }
        importMessage = msg
    }

    // MARK: Timetable

    var hasTimetable: Bool { !data.lessons.isEmpty || !data.calendarLessons.isEmpty }

    func upsert(_ l: Lesson) {
        guard !isReadOnly else { return }
        if let i = data.lessons.firstIndex(where: { $0.id == l.id }) { data.lessons[i] = l } else { data.lessons.append(l) }
        save()
    }

    func deleteLesson(_ id: UUID) {
        guard !isReadOnly else { return }
        data.lessons.removeAll { $0.id == id }
        save()
    }

    func setFree(_ days: [Date], _ isFree: Bool) {
        guard !isReadOnly else { return }
        data.setFree(days, isFree)
        save()
    }

    func assignLessons(named title: String, to subject: UUID?) {
        guard !isReadOnly else { return }
        data.assignLessons(named: title, to: subject)
        save()
    }
}
