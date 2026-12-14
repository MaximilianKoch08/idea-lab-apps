import Foundation

/// A realistic attic flat for the example and the screenshots: the contract says 78 m², the sloped
/// bedroom and the balcony pull the real Wohnfläche well below that. Kaltmiete 590 € (about 7,56 €/m² on paper).
public enum SampleData {
    public static func flat(now: Date = Date()) -> Flat {
        let wohnzimmer = Room(
            name: "Wohnzimmer", kind: .wohnraum,
            shape: .polygon([Point(0, 0), Point(6.00, 0), Point(6.00, 3.40), Point(5.10, 3.40), Point(5.10, 4.50), Point(0, 4.50)]),
            source: .scan, ceilingHeight: 2.62,
            deductions: [
                Deduction(kind: .schornstein, area: 0.60 * 0.40),
                Deduction(kind: .pfeiler, area: 0.30 * 0.30),
            ],
            niches: [Niche(kind: .fenster, width: 1.20, depth: 0.25, reachesFloor: true)])
        let schlafzimmer = Room(
            name: "Schlafzimmer (Dachschräge)", kind: .wohnraum,
            shape: .polygon([Point(0, 0), Point(4.80, 0), Point(4.80, 4.20), Point(0, 4.20)]),
            source: .scan, ceilingHeight: 2.45,
            slopes: [Slope(wallLength: 4.80, depthUnder2m: 1.30, depthUnder1m: 0.50)])
        let kueche = Room(
            name: "Küche", kind: .kueche,
            shape: .polygon([Point(0, 0), Point(3.40, 0), Point(3.40, 3.20), Point(0, 3.20)]),
            source: .scan, ceilingHeight: 2.45,
            niches: [Niche(kind: .tuer, width: 0.90, depth: 0.30, reachesFloor: true)])
        let bad = Room(name: "Bad", kind: .bad, shape: .rectangles([RectPiece(length: 2.60, width: 2.40)]))
        let flur = Room(name: "Flur", kind: .flur,
                        shape: .rectangles([RectPiece(length: 4.80, width: 1.25), RectPiece(length: 1.40, width: 1.50)]))
        let balkon = Room(name: "Balkon", kind: .balkon, shape: .rectangles([RectPiece(length: 3.60, width: 1.40)]))
        return Flat(name: "Dachgeschoss Lindenstraße", address: "Lindenstraße 14, 04177 Leipzig", contractArea: 78,
                    coldRent: 590,
                    rooms: [wohnzimmer, schlafzimmer, kueche, bad, flur, balkon], createdAt: now)
    }
}
