import Foundation

/// What a room is. Decides how much of its floor counts under the Wohnflächenverordnung (WoFlV §2, §4).
public enum RoomKind: String, Codable, CaseIterable, Identifiable {
    // Inside the flat: 100 %.
    case wohnraum, kueche, bad, flur, abstellraum
    // Closed on all sides: 100 % if heatable, 50 % if not (§4 Nr. 3).
    case wintergartenBeheizt, wintergartenUnbeheizt, schwimmbadBeheizt, schwimmbadUnbeheizt
    // Outside: usually 25 %, at most 50 % (§4 Nr. 4).
    case balkon, loggia, dachgarten, terrasse
    // Zubehörräume: not part of the Wohnfläche at all (§2 Abs. 3 Nr. 1).
    case keller, waschkueche, heizungsraum, garage, dachboden

    public var id: String { rawValue }

    public enum Group: String, CaseIterable {
        case innen, geschlossen, aussen, zubehoer

        public var label: String {
            switch self {
            case .innen: return "In der Wohnung"
            case .geschlossen: return "Wintergarten, Schwimmbad"
            case .aussen: return "Balkon, Loggia, Terrasse"
            case .zubehoer: return "Zählt nicht zur Wohnfläche"
            }
        }

        public var kinds: [RoomKind] { RoomKind.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .wohnraum, .kueche, .bad, .flur, .abstellraum: return .innen
        case .wintergartenBeheizt, .wintergartenUnbeheizt, .schwimmbadBeheizt, .schwimmbadUnbeheizt: return .geschlossen
        case .balkon, .loggia, .dachgarten, .terrasse: return .aussen
        case .keller, .waschkueche, .heizungsraum, .garage, .dachboden: return .zubehoer
        }
    }

    public var label: String {
        switch self {
        case .wohnraum: return "Wohn- oder Schlafraum"
        case .kueche: return "Küche"
        case .bad: return "Bad oder WC"
        case .flur: return "Flur oder Diele"
        case .abstellraum: return "Abstellraum in der Wohnung"
        case .wintergartenBeheizt: return "Wintergarten, beheizbar"
        case .wintergartenUnbeheizt: return "Wintergarten, nicht beheizbar"
        case .schwimmbadBeheizt: return "Schwimmbad, beheizbar"
        case .schwimmbadUnbeheizt: return "Schwimmbad, nicht beheizbar"
        case .balkon: return "Balkon"
        case .loggia: return "Loggia"
        case .dachgarten: return "Dachgarten"
        case .terrasse: return "Terrasse"
        case .keller: return "Keller"
        case .waschkueche: return "Waschküche"
        case .heizungsraum: return "Heizungsraum"
        case .garage: return "Garage"
        case .dachboden: return "Dachboden (nicht ausgebaut)"
        }
    }

    /// Share of the (height-weighted) floor that counts. Balconies and the like: 25 %, or 50 % when the user
    /// says they are of high quality (WoFlV allows "höchstens jedoch zur Hälfte").
    public func factor(highQualityOutdoor: Bool) -> Double {
        switch group {
        case .innen: return 1
        case .geschlossen:
            return (self == .wintergartenUnbeheizt || self == .schwimmbadUnbeheizt) ? 0.5 : 1
        case .aussen: return highQualityOutdoor ? 0.5 : 0.25
        case .zubehoer: return 0
        }
    }

    /// Rough guess from a room name, for scans and quick entry.
    public static func guess(from name: String) -> RoomKind {
        let n = name.lowercased()
        let table: [(String, RoomKind)] = [
            ("küche", .kueche), ("kueche", .kueche), ("bad", .bad), ("wc", .bad), ("dusche", .bad),
            ("flur", .flur), ("diele", .flur), ("abstell", .abstellraum), ("speis", .abstellraum),
            ("balkon", .balkon), ("loggia", .loggia), ("dachgarten", .dachgarten), ("terrasse", .terrasse),
            ("wintergarten", .wintergartenUnbeheizt), ("keller", .keller), ("wasch", .waschkueche),
            ("heizung", .heizungsraum), ("garage", .garage), ("dachboden", .dachboden),
        ]
        return table.first { n.contains($0.0) }?.1 ?? .wohnraum
    }
}

public enum MeasureSource: String, Codable {
    /// LiDAR scan with RoomPlan: about ±2 % on the floor area.
    case scan
    /// Folding rule or laser distance meter: about ±1 %.
    case manual

    public var tolerance: Double { self == .scan ? 0.02 : 0.01 }

    public var label: String { self == .scan ? "Scan" : "von Hand" }
}

/// A sloped ceiling along one wall, measured from that wall into the room:
/// how deep the strip is where the clear height is below 2 m, and below 1 m.
public struct Slope: Codable, Equatable, Identifiable {
    public var id: UUID
    public var wallLength: Double
    public var depthUnder2m: Double
    public var depthUnder1m: Double

    public init(id: UUID = UUID(), wallLength: Double, depthUnder2m: Double, depthUnder1m: Double) {
        self.id = id
        self.wallLength = wallLength
        self.depthUnder2m = depthUnder2m
        self.depthUnder1m = depthUnder1m
    }

    /// Floor under less than 1 m clear height (counts 0 %).
    public var areaUnder1m: Double { max(0, wallLength) * max(0, min(depthUnder1m, depthUnder2m)) }
    /// Floor between 1 m and 2 m clear height (counts 50 %).
    public var areaBetween1and2m: Double {
        max(0, wallLength) * max(0, depthUnder2m - max(0, min(depthUnder1m, depthUnder2m)))
    }
}

/// Something standing on the floor that may be subtracted (WoFlV §3 Abs. 3).
public struct Deduction: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, CaseIterable {
        case schornstein, pfeiler, vormauerung, treppe, sonstiges

        public var label: String {
            switch self {
            case .schornstein: return "Schornstein"
            case .pfeiler: return "Pfeiler oder Säule"
            case .vormauerung: return "Vormauerung"
            case .treppe: return "Treppe"
            case .sonstiges: return "Sonstiges"
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    public var area: Double
    /// Height in metres; nil means floor to ceiling.
    public var height: Double?
    /// Number of steps (risers), only for stairs.
    public var steps: Int

    public init(id: UUID = UUID(), kind: Kind, area: Double, height: Double? = nil, steps: Int = 0) {
        self.id = id
        self.kind = kind
        self.area = area
        self.height = height
        self.steps = steps
    }
}

/// A niche in a wall. Only window and open wall niches reaching the floor and deeper than 13 cm add to the floor
/// (§3 Abs. 2 Nr. 2); door niches never do (§3 Abs. 3 Nr. 3).
public struct Niche: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, CaseIterable {
        case fenster, wand, tuer

        public var label: String {
            switch self {
            case .fenster: return "Fensternische"
            case .wand: return "Wandnische"
            case .tuer: return "Türnische"
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    public var width: Double
    public var depth: Double
    public var reachesFloor: Bool

    public init(id: UUID = UUID(), kind: Kind, width: Double, depth: Double, reachesFloor: Bool) {
        self.id = id
        self.kind = kind
        self.width = width
        self.depth = depth
        self.reachesFloor = reachesFloor
    }

    public var area: Double { max(0, width) * max(0, depth) }
}

public struct Room: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: RoomKind
    public var shape: FloorShape
    public var source: MeasureSource
    /// Clear height of the flat part of the ceiling; nil = normal height (2 m or more).
    public var ceilingHeight: Double?
    public var slopes: [Slope]
    public var deductions: [Deduction]
    public var niches: [Niche]
    /// Balcony, loggia, roof garden or terrace of high quality: counted at 50 % instead of 25 %.
    public var highQualityOutdoor: Bool

    public init(id: UUID = UUID(), name: String, kind: RoomKind, shape: FloorShape, source: MeasureSource = .manual,
                ceilingHeight: Double? = nil, slopes: [Slope] = [], deductions: [Deduction] = [],
                niches: [Niche] = [], highQualityOutdoor: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.shape = shape
        self.source = source
        self.ceilingHeight = ceilingHeight
        self.slopes = slopes
        self.deductions = deductions
        self.niches = niches
        self.highQualityOutdoor = highQualityOutdoor
    }
}

public struct Flat: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var address: String
    /// Wohnfläche written in the rental contract, in m².
    public var contractArea: Double?
    public var rooms: [Room]
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, address: String = "", contractArea: Double? = nil,
                rooms: [Room] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.address = address
        self.contractArea = contractArea
        self.rooms = rooms
        self.createdAt = createdAt
    }
}

/// Everything the app stores, as one JSON file.
public struct AppData: Codable, Equatable {
    public var version: Int
    public var flats: [Flat]

    public init(flats: [Flat] = []) {
        self.version = 1
        self.flats = flats
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(self)
    }

    /// A damaged or unknown file gives empty data instead of a crash.
    public static func decode(_ data: Data) -> AppData {
        (try? JSONDecoder().decode(AppData.self, from: data)) ?? AppData()
    }
}
