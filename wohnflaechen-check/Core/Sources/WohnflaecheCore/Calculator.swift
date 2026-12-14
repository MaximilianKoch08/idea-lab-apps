import Foundation

/// One line of a room's calculation, e.g. "Schornstein  −0,24 m²".
public struct BreakdownLine: Equatable {
    public let label: String
    public let detail: String?
    /// Effect on the counted area in m² (signed). 0 for items listed but not applied.
    public let amount: Double
    public let applied: Bool

    public init(label: String, detail: String? = nil, amount: Double, applied: Bool = true) {
        self.label = label
        self.detail = detail
        self.amount = amount
        self.applied = applied
    }
}

public struct RoomResult: Equatable {
    public let roomID: UUID
    public let name: String
    /// Floor area between the finished walls.
    public let grossArea: Double
    public let deducted: Double
    public let nichesAdded: Double
    /// gross − deducted + niches.
    public let netArea: Double
    public let areaUnder1m: Double
    public let areaBetween1and2m: Double
    public let heightFactor: Double
    public let kindFactor: Double
    /// Counted Wohnfläche, rounded to 2 decimals.
    public let counted: Double
    /// Measurement uncertainty of `counted` in m² (not rounded).
    public let tolerance: Double
    public let lines: [BreakdownLine]

    /// counted / net floor: 1.0 for a normal room, 0.25 for a balcony, 0.78 for a room under a slope.
    public var share: Double { netArea > 0 ? counted / netArea : 0 }
}

public enum Verdict: Equatable {
    case noContract
    /// The contract figure lies inside the measured range.
    case withinMeasurementError
    case smallerWithinTenPercent
    case largerWithinTenPercent
    /// Smaller than the contract by about 10 %: the measured range crosses the 10 % line.
    case nearTenPercentLine
    case moreThanTenPercentSmaller
    case moreThanTenPercentLarger

    public var isWarning: Bool { self == .moreThanTenPercentSmaller || self == .nearTenPercentLine }
}

public struct FlatResult: Equatable {
    public let rooms: [RoomResult]
    /// Sum of the rounded room values.
    public let total: Double
    /// ± in m², rounded to 2 decimals.
    public let tolerance: Double
    public let low: Double
    public let high: Double
    public let contractArea: Double?
    /// total − contract, rounded.
    public let difference: Double?
    /// (total − contract) / contract × 100.
    public let percent: Double?
    public let verdict: Verdict
    /// The rules this result was calculated by.
    public let method: AreaMethod
    /// The total under the other method (II. BV for a WoFlV result and the other way round), for comparison.
    public let otherMethodTotal: Double
    /// Rent possibly paid too much; only when the flat is more than 10 % smaller and the Kaltmiete is known.
    public let overpayment: Overpayment?
}

/// Kaltmiete possibly paid too much because the flat is more than 10 % smaller than the contract says
/// (BGH VIII ZR 295/03: the rent is reduced in proportion to the shortfall). Information, not a claim.
public struct Overpayment: Equatable {
    /// Monthly Kaltmiete from the contract, in €.
    public let coldRent: Double
    /// coldRent × (contract − top of the measured range) / contract, rounded to cents. The headline figure.
    public let monthlyConservative: Double
    /// The same with the measured total instead of the top of the range, rounded to cents.
    public let monthlyMeasured: Double
    /// monthlyConservative × 36, rounded to cents.
    public let threeYearsConservative: Double

    public static let months = 36
}

/// Wohnflächenverordnung (WoFlV, 2004) as the app applies it. Assumptions are written next to each rule.
public enum WoFlV {
    public static let fullHeight = 2.0
    public static let halfHeight = 1.0

    /// §4 Nr. 1–2: ≥ 2 m counts fully, 1 m to under 2 m half, under 1 m not at all.
    public static func heightFactor(_ clearHeight: Double?) -> Double {
        guard let h = clearHeight else { return 1 }
        if h >= fullHeight { return 1 }
        if h >= halfHeight { return 0.5 }
        return 0
    }

    /// §3 Abs. 3 Nr. 1–2: chimneys, pillars, columns and wall linings over 1,50 m high and over 0,1 m²
    /// are not counted; stairs with more than three steps (and their landings) are not counted.
    /// Returns nil when the item is subtracted, else the reason it is not.
    /// II. BV § 43 Abs. 3: only when they run through the full room height (and are over 0,1 m²).
    /// `roomHeight` is the room's clear height; nil means a normal ceiling, taken as 2 m for this check.
    public static func reasonNotDeducted(_ d: Deduction, method: AreaMethod = .woflv, roomHeight: Double? = nil) -> String? {
        switch d.kind {
        case .treppe:
            return d.steps > 3 ? nil : "höchstens 3 Stufen, zählt mit"
        case .sonstiges:
            return nil
        case .schornstein, .pfeiler, .vormauerung:
            if d.area <= 0.1 { return "höchstens 0,1 m², zählt mit" }
            guard let h = d.height else { return nil }
            switch method {
            case .woflv:
                return h <= 1.5 ? "nicht höher als 1,50 m, zählt mit" : nil
            case .zweiteBV:
                // 5 cm leeway for measuring; a pillar 2,45 m high in a 2,50 m room is floor to ceiling.
                return h < (roomHeight ?? fullHeight) - 0.05 ? "nicht raumhoch, zählt mit (II. BV)" : nil
            }
        }
    }

    /// §3 Abs. 2 Nr. 2 and Abs. 3 Nr. 3. Returns nil when the niche adds to the floor, else the reason.
    public static func reasonNicheNotCounted(_ n: Niche) -> String? {
        if n.kind == .tuer { return "Türnischen zählen nicht" }
        if !n.reachesFloor { return "reicht nicht bis zum Boden" }
        if n.depth <= 0.13 { return "nicht tiefer als 13 cm" }
        return nil
    }

    public static func evaluate(_ room: Room, method: AreaMethod = .woflv) -> RoomResult {
        var lines: [BreakdownLine] = []
        let gross = room.shape.area
        lines.append(BreakdownLine(label: "Grundfläche", detail: shapeDetail(room), amount: gross))

        var deducted = 0.0
        for d in room.deductions {
            if let reason = reasonNotDeducted(d, method: method, roomHeight: room.ceilingHeight) {
                lines.append(BreakdownLine(label: d.kind.label, detail: "\(Format.area(d.area)), \(reason)", amount: 0, applied: false))
            } else {
                deducted += d.area
                let detail = d.kind == .treppe ? "\(d.steps) Stufen" : nil
                lines.append(BreakdownLine(label: d.kind.label, detail: detail, amount: -d.area))
            }
        }
        var niches = 0.0
        for n in room.niches {
            if let reason = reasonNicheNotCounted(n) {
                lines.append(BreakdownLine(label: n.kind.label, detail: "\(Format.area(n.area)), \(reason)", amount: 0, applied: false))
            } else {
                niches += n.area
                lines.append(BreakdownLine(label: n.kind.label, detail: "bodentief, \(Format.number(n.depth * 100, decimals: 0)) cm tief", amount: n.area))
            }
        }
        let net = max(0, gross - deducted + niches)

        // Sloped parts can never be more than the floor itself.
        var under1 = min(room.slopes.reduce(0) { $0 + $1.areaUnder1m }, net)
        var between = min(room.slopes.reduce(0) { $0 + $1.areaBetween1and2m }, net - under1)
        under1 = max(0, under1)
        between = max(0, between)
        let full = net - under1 - between

        let hf = heightFactor(room.ceilingHeight)
        let betweenFactor = min(0.5, hf)
        if hf < 1, let h = room.ceilingHeight {
            lines.append(BreakdownLine(label: "Raumhöhe \(Format.length(h))",
                                       detail: hf == 0 ? "unter 1 m, zählt nicht" : "unter 2 m, zählt zur Hälfte",
                                       amount: -full * (1 - hf)))
        }
        if between > 0 {
            lines.append(BreakdownLine(label: "Dachschräge 1 bis 2 m hoch",
                                       detail: "\(Format.area(between)) zur Hälfte", amount: -between * (1 - betweenFactor)))
        }
        if under1 > 0 {
            lines.append(BreakdownLine(label: "Dachschräge unter 1 m hoch",
                                       detail: "\(Format.area(under1)) zählen nicht", amount: -under1))
        }
        let heightWeighted = full * hf + between * betweenFactor

        let kf = room.kind.factor(highQualityOutdoor: room.highQualityOutdoor, method: method)
        if kf < 1 {
            let detail: String
            switch (room.kind.group, method) {
            case (.aussen, .zweiteBV), (.geschlossen, .zweiteBV): detail = "zur Hälfte (II. BV)"
            case (.aussen, .woflv): detail = kf == 0.5 ? "zur Hälfte (hochwertig)" : "zu einem Viertel"
            case (.geschlossen, .woflv): detail = "nicht beheizbar, zur Hälfte"
            default: detail = "Zubehörraum, zählt nicht"
            }
            lines.append(BreakdownLine(label: room.kind.label, detail: detail, amount: -heightWeighted * (1 - kf)))
        }
        let counted = Format.round(heightWeighted * kf)

        return RoomResult(roomID: room.id, name: room.name, grossArea: gross, deducted: deducted, nichesAdded: niches,
                          netArea: net, areaUnder1m: under1, areaBetween1and2m: between, heightFactor: hf,
                          kindFactor: kf, counted: counted, tolerance: counted * room.source.tolerance, lines: lines)
    }

    static func shapeDetail(_ room: Room) -> String {
        switch room.shape {
        case .polygon(let pts):
            return room.source == .scan ? "Scan, \(pts.count) Ecken" : "\(pts.count) Ecken"
        case .rectangles(let pieces):
            return pieces.map { "\(Format.number($0.length)) × \(Format.number($0.width)) m" }.joined(separator: " + ")
        }
    }

    /// Sum of the rounded room values under one method.
    static func total(_ rooms: [RoomResult]) -> Double { Format.round(rooms.reduce(0) { $0 + $1.counted }) }

    public static func evaluate(_ flat: Flat) -> FlatResult {
        let method = flat.method
        let rooms = flat.rooms.map { evaluate($0, method: method) }
        let total = Self.total(rooms)
        let other = Self.total(flat.rooms.map { evaluate($0, method: method.other) })
        let tol = Format.round(rooms.reduce(0) { $0 + $1.tolerance })
        let low = Format.round(total - tol), high = Format.round(total + tol)
        guard let c = flat.contractArea, c > 0 else {
            return FlatResult(rooms: rooms, total: total, tolerance: tol, low: low, high: high, contractArea: nil,
                              difference: nil, percent: nil, verdict: .noContract, method: method,
                              otherMethodTotal: other, overpayment: nil)
        }
        let diff = Format.round(total - c)
        let pct = (total - c) / c * 100
        let v = verdict(total: total, low: low, high: high, contract: c)
        let over = v == .moreThanTenPercentSmaller
            ? overpayment(coldRent: flat.coldRent, contract: c, total: total, high: high) : nil
        return FlatResult(rooms: rooms, total: total, tolerance: tol, low: low, high: high, contractArea: c,
                          difference: diff, percent: pct, verdict: v, method: method,
                          otherMethodTotal: other, overpayment: over)
    }

    /// Rent reduction in proportion to the missing area. Nil without a (positive) Kaltmiete.
    /// Callers only use it when the verdict is "more than 10 % smaller".
    public static func overpayment(coldRent: Double?, contract c: Double, total: Double, high: Double) -> Overpayment? {
        guard let rent = coldRent, rent > 0, c > 0, high < c else { return nil }
        let conservative = Format.round(rent * (c - high) / c)
        let measured = Format.round(rent * (c - total) / c)
        return Overpayment(coldRent: rent, monthlyConservative: conservative, monthlyMeasured: measured,
                           threeYearsConservative: Format.round(conservative * Double(Overpayment.months)))
    }

    /// BGH: a deviation of more than 10 % counts. "More than" is strict: exactly 10 % is not enough.
    public static func verdict(total: Double, low: Double, high: Double, contract c: Double) -> Verdict {
        let pct = (total - c) / c * 100
        let highPct = (high - c) / c * 100
        let lowPct = (low - c) / c * 100
        if highPct < -10 { return .moreThanTenPercentSmaller }
        if lowPct < -10 { return .nearTenPercentLine }
        if low <= c && c <= high { return .withinMeasurementError }
        if pct > 10 { return .moreThanTenPercentLarger }
        return pct < 0 ? .smallerWithinTenPercent : .largerWithinTenPercent
    }
}
