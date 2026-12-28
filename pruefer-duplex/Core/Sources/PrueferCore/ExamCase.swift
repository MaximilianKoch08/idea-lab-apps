import Foundation

/// The case format. Property names follow the German JSON keys, so the files decode unchanged.
public struct ExamCase: Codable, Sendable {
    public enum Scale: String, Codable, Sendable { case jura18, med5 }

    public let id, titel, fach, pruefung: String
    public let skala: Scale
    public let stand, herkunft, fachpruefung: String
    public let format, formatQuellen, sitze: [String]
    public let sprecher: Int
    public let sachverhalt: [String]
    public let eroeffnung, start: String
    public let fragen: [Question]
    public let quellen: [String: Source]
    public let bewusstAusgelassen: String?

    public func question(_ id: String) -> Question? { fragen.first { $0.id == id } }
}

public struct Source: Codable, Sendable {
    public let label, url: String
    /// False means nobody compared the case with this source. Show that in the UI.
    public let geprueft: Bool
}

public struct Question: Codable, Sendable, Identifiable {
    public let id, thema: String
    public let gewicht: Double
    public let frage: String
    public let maxWoerter: Int
    public let obersatz: Thesis?
    public let punkte: [ExpectedPoint]
    public let fehler: [TypicalError]
    public let nachfragen: [FollowUp]
    public let weiter: [Branch]
    public let quellen: [String]
    public let muster: String
}

public struct Thesis: Codable, Sendable {
    public let abWoertern: Int
    public let muster: [String]
    public let einwand: String
}

public struct ExpectedPoint: Codable, Sendable, Identifiable {
    public let id: String
    public let gewicht: Double
    public let text: String
    public let muster: [String]
    public let pflicht: Bool?
    /// The point counts whether or not the sentence is negated.
    public let negEgal: Bool?
    public var isRequired: Bool { pflicht ?? false }
}

public struct TypicalError: Codable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case gefaehrlich, falsch, falscheNorm = "falsche_norm" }
    public let id: String
    public let art: Kind
    public let abzug: Double
    public let text: String
    public let muster: [String]
    public let einwand: String
    /// Patterns that make the same words correct, for example "früher" next to the old time limit.
    public let ausser: [String]?
}

public struct FollowUp: Codable, Sendable { public let fehlt, text: String }

public struct Branch: Codable, Sendable {
    public enum Condition: String, Codable, Sendable { case stark, schwach }
    public let wenn: Condition?
    public let zu: String?
}
