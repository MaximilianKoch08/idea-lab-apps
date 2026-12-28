import Foundation
import Observation
import PrueferCore

/// One exam on disk. Nothing leaves the phone; there is no network code in this app.
struct SavedExam: Codable, Identifiable, Hashable {
    var id = UUID()
    var caseID: String
    var started = Date()
    var state: ExamState
    /// Answers read by the on-device model, and answers graded by keywords only.
    var readByModel = 0, keywordsOnly = 0
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var engine: ExamEngine? { (try? Library.examCase(caseID)).flatMap { try? ExamEngine($0, state: state) } }
}

@MainActor @Observable
final class ExamStore {
    private(set) var exams: [SavedExam] = []
    let cases: [ExamCase] = (try? Library.cases()) ?? []
    @ObservationIgnored private let folder = URL.applicationSupportDirectory.appending(path: "Pruefungen")

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        exams = files.compactMap { try? JSONDecoder().decode(SavedExam.self, from: Data(contentsOf: $0)) }
            .filter { $0.engine != nil }.sorted { $0.started > $1.started }
    }
    var running: [SavedExam] { exams.filter { !$0.state.ended } }
    var finished: [SavedExam] { exams.filter(\.state.ended) }

    func save(_ e: SavedExam) {
        if let i = exams.firstIndex(of: e) { exams[i] = e } else { exams.insert(e, at: 0) }
        try? JSONEncoder().encode(e).write(to: file(e), options: [.atomic, .completeFileProtection])
    }
    func delete(_ e: SavedExam) {
        exams.removeAll { $0 == e }
        try? FileManager.default.removeItem(at: file(e))
    }
    private func file(_ e: SavedExam) -> URL { folder.appending(path: e.id.uuidString + ".json") }
}
