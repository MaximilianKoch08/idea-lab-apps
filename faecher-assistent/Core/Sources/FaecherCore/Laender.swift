import Foundation

/// The student's Land. Only used for the names of the Halbjahre so far (later: Abitur rules, Unterkurse).
/// Stored as the two-letter code; an unknown code (a newer build) reads as "not chosen".
public enum Bundesland: String, Codable, CaseIterable, Identifiable, Sendable {
    case badenWuerttemberg = "BW", bayern = "BY", berlin = "BE", brandenburg = "BB", bremen = "HB", hamburg = "HH"
    case hessen = "HE", mecklenburgVorpommern = "MV", niedersachsen = "NI", nordrheinWestfalen = "NW"
    case rheinlandPfalz = "RP", saarland = "SL", sachsen = "SN", sachsenAnhalt = "ST", schleswigHolstein = "SH"
    case thueringen = "TH"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .badenWuerttemberg: return "Baden-Württemberg"
        case .bayern: return "Bayern"
        case .berlin: return "Berlin"
        case .brandenburg: return "Brandenburg"
        case .bremen: return "Bremen"
        case .hamburg: return "Hamburg"
        case .hessen: return "Hessen"
        case .mecklenburgVorpommern: return "Mecklenburg-Vorpommern"
        case .niedersachsen: return "Niedersachsen"
        case .nordrheinWestfalen: return "Nordrhein-Westfalen"
        case .rheinlandPfalz: return "Rheinland-Pfalz"
        case .saarland: return "Saarland"
        case .sachsen: return "Sachsen"
        case .sachsenAnhalt: return "Sachsen-Anhalt"
        case .schleswigHolstein: return "Schleswig-Holstein"
        case .thueringen: return "Thüringen"
        }
    }

    /// Under the Land picker: what the choice does. nil = nothing chosen yet.
    public static func pickerFooter(_ land: Bundesland?) -> String {
        guard let land else {
            let named = allCases.filter { $0.scheme != .generic }.map(\.name).sorted()
            let list = named.dropLast().joined(separator: ", ") + (named.count > 1 ? " und " : "") + (named.last ?? "")
            return "Wähle dein Bundesland: In \(list) heißen die Halbjahre dann wie an der Schule. Eingetragene Noten bleiben, wie sie sind."
        }
        if land.scheme == .generic {
            return "Für \(land.name) kennt die App die Namen der Halbjahre noch nicht; sie heißen hier \(land.scheme.range)."
        }
        return "In \(land.name) heißen die Halbjahre \(land.scheme.range). Eingetragene Noten bleiben, wie sie sind."
    }

    /// First-launch page, under the Bundesland menu: one short line on what the choice is for.
    public static func startHint(_ land: Bundesland?) -> String {
        guard let land else { return "Damit die Halbjahre bei deinen Noten heißen wie an deiner Schule." }
        if land.scheme == .generic { return "Die Halbjahre heißen in der App \(land.scheme.range)." }
        return "Deine Halbjahre heißen \(land.scheme.range)."
    }

    /// Länder without their own scheme yet use the generic names (E1, E2, Q1.1 to Q2.2).
    public var scheme: HalbjahrScheme {
        switch self {
        case .bayern: return .bayern
        case .badenWuerttemberg: return .badenWuerttemberg
        case .hessen: return .hessen
        case .nordrheinWestfalen: return .nordrheinWestfalen
        default: return .generic
        }
    }
}

/// How a Land names the Halbjahre of its Oberstufe. Grades always store the generic slot (`Halbjahr`, written as
/// "E1" … "Q2.2"), so switching the Land only changes labels and never touches saved grades; older builds still
/// read every grade.
///
/// Slots: E1/E2 = the two Halbjahre of the Einführungsphase, Q1.1 … Q2.2 = the four of the Qualifikationsphase.
/// A Land whose Einführungsphase is graded in Noten rather than points (Bayern, Baden-Württemberg) offers only
/// the four Q slots; grades already filed under E1/E2 still show, under their generic names.
public struct HalbjahrScheme: Equatable, Sendable {
    /// Slots offered for new grades, in school order.
    public let halbjahre: [Halbjahr]
    private let labels: [Halbjahr: String]

    init(_ pairs: KeyValuePairs<Halbjahr, String>) {
        halbjahre = pairs.map { $0.key }
        labels = Dictionary(uniqueKeysWithValues: pairs.map { ($0.key, $0.value) })
    }

    /// The name at school; slots outside the scheme keep their generic name.
    public func label(_ h: Halbjahr) -> String { labels[h] ?? h.rawValue }

    /// "E1 bis Q4", "12/1 bis 13/2".
    public var range: String {
        guard let first = halbjahre.first, let last = halbjahre.last else { return "" }
        return "\(label(first)) bis \(label(last))"
    }

    /// E1, E2, Q1.1, Q1.2, Q2.1, Q2.2. Also used for Niedersachsen: its Oberstufe is one Einführungsphase year
    /// (11) and a two-year Qualifikationsphase (12, 13; VO-GO § 1, mk.niedersachsen.de), so the generic slots fit,
    /// but how schools there label the four Q-Halbjahre (12/1 … 13/2 or Q1 … Q4) was not confirmed from an
    /// official source, so the generic names stay until it is.
    public static let generic = HalbjahrScheme([.e1: "E1", .e2: "E2", .q11: "Q1.1", .q12: "Q1.2", .q21: "Q2.1",
                                                .q22: "Q2.2"])

    /// NRW: Einführungsphase EF, Qualifikationsphase Q1 and Q2 (also after the return to G9, where the EF moved
    /// from class 10 to 11). From general knowledge, not checked against an official page in run 8.
    public static let nordrheinWestfalen = HalbjahrScheme([.e1: "EF.1", .e2: "EF.2", .q11: "Q1.1", .q12: "Q1.2",
                                                           .q21: "Q2.1", .q22: "Q2.2"])

    /// Bayern, neunjähriges Gymnasium: Qualifikationsphase = Jahrgangsstufen 12 and 13, each in two
    /// Ausbildungsabschnitte 12/1, 12/2, 13/1, 13/2 (BayEUG Art. 9 Abs. 4; first G9 Abitur 2026, so this is the
    /// scheme for 2026/27). Jahrgangsstufe 11 is not part of it and is graded in Noten.
    public static let bayern = HalbjahrScheme([.q11: "12/1", .q12: "12/2", .q21: "13/1", .q22: "13/2"])

    /// Baden-Württemberg: Kursstufe = erste und zweite Jahrgangsstufe (J1, J2) with Kurshalbjahre 1 to 4
    /// (Leitfaden Abitur 2028, km.baden-wuerttemberg.de). The Einführungsphase (class 10) is graded in Noten.
    public static let badenWuerttemberg = HalbjahrScheme([.q11: "J1.1", .q12: "J1.2", .q21: "J2.1", .q22: "J2.2"])

    /// Hessen: Einführungsphase E1/E2 (already in points), Qualifikationsphase Q1 to Q4 (kultus.hessen.de,
    /// HKM Lehrpläne "Einführungsphase (E1 und E2)", "Qualifikationsphase (Q1 bis Q4)").
    public static let hessen = HalbjahrScheme([.e1: "E1", .e2: "E2", .q11: "Q1", .q12: "Q2", .q21: "Q3", .q22: "Q4"])
}

extension Halbjahr {
    /// Reads a stored value: the generic names this app writes, and the school names of the schemes where they are
    /// unambiguous (EF.1, 13/2, J2.2, Q3 …), in case a file was written by hand or by a later build. Left out on
    /// purpose: "Q2" (Hessen: second Halbjahr, NRW: second year) and "12/1", "12/2" (Bayern G9: first year of the
    /// Qualifikationsphase, Bayern G8 and BW G8: second year). nil for anything else.
    public init?(stored raw: String) {
        if let h = Halbjahr(rawValue: raw) { self = h; return }
        let key = raw.trimmingCharacters(in: .whitespaces).uppercased()
            .replacingOccurrences(of: "/", with: ".").replacingOccurrences(of: " ", with: "")
        guard let h = Halbjahr.schoolNames[key] else { return nil }
        self = h
    }

    private static let schoolNames: [String: Halbjahr] = [
        "E.1": .e1, "E.2": .e2, "EF.1": .e1, "EF.2": .e2, "EF1": .e1, "EF2": .e2,
        "Q1": .q11, "Q3": .q21, "Q4": .q22, "Q11": .q11, "Q12": .q12, "Q21": .q21, "Q22": .q22,
        "13.1": .q21, "13.2": .q22,
        "J1.1": .q11, "J1.2": .q12, "J2.1": .q21, "J2.2": .q22,
    ]
}
