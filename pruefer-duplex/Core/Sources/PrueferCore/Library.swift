import Foundation

/// The files that ship with the package: two cases, 12 written candidates, 6 answers in own words.
public enum Library {
    public static let caseIDs = ["zivilrecht-lastenrad", "m3-brustschmerz"]

    public static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: "Cases/" + name, withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
        return try Data(contentsOf: url)
    }
    public static func examCase(_ id: String) throws -> ExamCase { try JSONDecoder().decode(ExamCase.self, from: data(id)) }
    public static func cases() throws -> [ExamCase] { try caseIDs.map(examCase) }

    /// A written candidate's answers per question, for demo runs and as wrong-answer controls.
    public static func answers(candidate id: String) throws -> [String: [String]] {
        struct File: Decodable { struct K: Decodable { let id: String; let antworten: [String: [String]] }; let kandidaten: [K] }
        return try JSONDecoder().decode(File.self, from: data("kandidaten")).kandidaten.first { $0.id == id }?.antworten ?? [:]
    }
}
