import Foundation

/// Wording for the result. Written as information, never as legal advice, and neutral (no "du"/"Sie")
/// so the same text works in the app and in the PDF a tenant may hand on.
/// Exception: `Overpayment.sentence` and `caveat` speak to the tenant in the app; the PDF uses `reportSentence`.
public extension Verdict {
    var title: String {
        switch self {
        case .noContract: return "Noch keine Vertragsfläche"
        case .withinMeasurementError: return "Stimmt im Rahmen der Messgenauigkeit"
        case .smallerWithinTenPercent: return "Kleiner als im Vertrag, unter 10 %"
        case .largerWithinTenPercent: return "Größer als im Vertrag, unter 10 %"
        case .nearTenPercentLine: return "Knapp an der 10-%-Grenze"
        case .moreThanTenPercentSmaller: return "Mehr als 10 % weniger als im Vertrag"
        case .moreThanTenPercentLarger: return "Mehr als 10 % größer als im Vertrag"
        }
    }

    func explanation(_ r: FlatResult) -> String {
        let diff = r.difference.map { Format.area(abs($0)) } ?? ""
        let pct = r.percent.map { Format.percent(abs($0)) } ?? ""
        switch self {
        case .noContract:
            return "Ohne die Fläche aus dem Mietvertrag ist kein Vergleich möglich."
        case .withinMeasurementError:
            return "Die Angabe im Mietvertrag liegt innerhalb der Messgenauigkeit von ±\(Format.area(r.tolerance)). "
                + "Gemessene und vertragliche Fläche stimmen praktisch überein."
        case .smallerWithinTenPercent:
            return "Die gemessene Fläche ist \(diff) (\(pct)) kleiner als im Mietvertrag. Bei einer Abweichung "
                + "von höchstens 10 % ist eine Mietminderung allein wegen der Fläche nach der Rechtsprechung des BGH "
                + "in der Regel nicht möglich. Für Mieterhöhungen und die Umlage der Betriebskosten zählt aber die "
                + "tatsächliche Fläche (BGH, 18.11.2015, VIII ZR 266/14; 30.05.2018, VIII ZR 220/17)."
        case .largerWithinTenPercent, .moreThanTenPercentLarger:
            return "Die gemessene Fläche ist \(diff) (\(pct)) größer als im Mietvertrag. Bei einer Mieterhöhung "
                + "darf die tatsächliche Fläche angesetzt werden (BGH, 18.11.2015, VIII ZR 266/14); die Kappungsgrenze "
                + "gilt dabei weiter."
        case .nearTenPercentLine:
            return "Die gemessene Fläche ist \(diff) (\(pct)) kleiner als im Mietvertrag. Innerhalb der "
                + "Messgenauigkeit von ±\(Format.area(r.tolerance)) kann die Abweichung knapp über oder knapp unter "
                + "10 % liegen. Ein Aufmaß durch einen Sachverständigen schafft hier Klarheit."
        case .moreThanTenPercentSmaller:
            return "Die gemessene Fläche ist \(diff) (\(pct)) kleiner als im Mietvertrag, auch wenn man die "
                + "Messgenauigkeit von ±\(Format.area(r.tolerance)) zugunsten des Vertrags ansetzt. Nach der "
                + "Rechtsprechung des BGH ist eine Abweichung von mehr als 10 % ein Mangel der Wohnung; die Miete "
                + "kann dann im Verhältnis der Abweichung gemindert sein (BGH, 24.03.2004, VIII ZR 295/03). Für "
                + "Mieterhöhungen und Betriebskosten zählt die tatsächliche Fläche (BGH, VIII ZR 266/14; VIII ZR 220/17)."
        }
    }
}

public extension Overpayment {
    /// "mindestens 63,54 € im Monat"
    var monthlyText: String { "mindestens \(Format.euro(monthlyConservative)) im Monat" }
    /// "bis zu 2.287 € für die letzten drei Jahre"
    var threeYearsText: String { "bis zu \(Format.euro(threeYearsConservative, decimals: 0)) für die letzten drei Jahre" }

    /// For the app, addressed to the tenant.
    var sentence: String {
        "Möglicherweise zu viel gezahlte Kaltmiete: \(monthlyText), \(threeYearsText). " + Self.caveat
    }

    static let caveat = "Ob und wie viel du zurückfordern kannst, hängt von Vertrag und Verjährung ab – keine Rechtsberatung."

    /// For the PDF, which may be handed to the landlord: neutral like the other report texts.
    var reportSentence: String {
        "Möglicherweise zu viel gezahlte Kaltmiete: \(monthlyText), \(threeYearsText) "
            + "(bei \(Format.euro(coldRent)) Kaltmiete im Monat, gerechnet mit der Obergrenze der Messgenauigkeit). "
            + "Ob und in welcher Höhe eine Rückforderung möglich ist, hängt von Vertrag und Verjährung ab – keine Rechtsberatung."
    }
}

public enum Wording {
    /// Shown before a scanned outline that is not a rectangle is replaced by its bounding box.
    /// "Als Rechteck 6,00 × 4,50 m = 27,00 m² statt 26,01 m² (+0,99 m²). Danach Länge und Breite von Hand anpassen."
    public static func rectangleConversion(from polygon: [Point]) -> String {
        let box = PolygonMath.boundingRectangle(polygon)
        let before = Format.round(PolygonMath.area(polygon))
        let after = Format.round(box.area)
        return "Als Rechteck \(Format.number(box.length)) × \(Format.number(box.width)) m = \(Format.area(after)) "
            + "statt \(Format.area(before)) (\(Format.signedArea(after - before))). Danach Länge und Breite von Hand anpassen."
    }

    /// Hint under the height field when the scanned ceiling is low. Nil from 2 m up.
    public static func lowScannedHeight(_ h: Double) -> String? {
        if h >= WoFlV.fullHeight { return nil }
        let effect = h >= WoFlV.halfHeight ? "unter 2 m zählt der Raum nur zur Hälfte" : "unter 1 m zählt der Raum gar nicht"
        return "Vom Scan: \(Format.length(h)). Bitte nachmessen – \(effect)."
    }

    public static let disclaimer = "Keine Rechtsberatung. Diese Berechnung ist eine Information nach bestem Wissen "
        + "auf Grundlage der Wohnflächenverordnung (WoFlV). Sie ersetzt kein Aufmaß durch Sachverständige und keine "
        + "Beratung durch einen Mieterverein oder eine Anwältin bzw. einen Anwalt."

    /// The rules as the app applies them, for the report and the info screen.
    public static let assumptions: [String] = [
        "Berechnet nach der Wohnflächenverordnung (WoFlV) vom 25.11.2003. Ob sie für einen Mietvertrag gilt, hängt "
            + "vom Vertrag ab; ist nichts anderes vereinbart, wird sie in der Regel herangezogen.",
        "Gemessen wird zwischen den fertigen Wandoberflächen (§ 3 Abs. 1). Ein Scan erfasst die sichtbaren Wände.",
        "Lichte Höhe ab 2 m zählt voll, von 1 m bis unter 2 m zur Hälfte, unter 1 m gar nicht (§ 4 Nr. 1 und 2).",
        "Schornsteine, Pfeiler, Säulen und Vormauerungen werden abgezogen, wenn sie höher als 1,50 m sind und mehr "
            + "als 0,1 m² Grundfläche haben; Treppen mit mehr als drei Stufen samt Absatz ebenfalls (§ 3 Abs. 3).",
        "Fenster- und Wandnischen zählen mit, wenn sie bis zum Boden reichen und tiefer als 13 cm sind; Türnischen "
            + "zählen nicht (§ 3 Abs. 2 und 3).",
        "Balkone, Loggien, Dachgärten und Terrassen zählen zu einem Viertel, bei hochwertiger Ausführung zur Hälfte "
            + "(§ 4 Nr. 4). Nicht beheizbare Wintergärten und Schwimmbäder zählen zur Hälfte (§ 4 Nr. 3).",
        "Keller, Waschküchen, Heizungsräume, Garagen und Dachböden außerhalb der Wohnung zählen nicht (§ 2 Abs. 3).",
        "Messgenauigkeit: ±2 % für gescannte, ±1 % für von Hand gemessene Räume. Daraus ergibt sich die Spanne.",
        "Jeder Raum wird auf zwei Nachkommastellen gerundet; die Gesamtfläche ist die Summe der gerundeten Werte.",
    ]
}
