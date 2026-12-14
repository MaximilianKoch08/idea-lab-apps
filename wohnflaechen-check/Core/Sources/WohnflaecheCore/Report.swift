import Foundation

public struct ReportRow: Equatable {
    public let label: String
    public let detail: String?
    /// Middle column, e.g. the counted share "50 %"; empty when not used.
    public let share: String
    public let value: String
    public let isTotal: Bool
    /// Listed for completeness but not applied (greyed out).
    public let isMuted: Bool

    public init(label: String, detail: String? = nil, share: String = "", value: String, isTotal: Bool = false, isMuted: Bool = false) {
        self.label = label
        self.detail = detail
        self.share = share
        self.value = value
        self.isTotal = isTotal
        self.isMuted = isMuted
    }
}

public struct ReportSection: Equatable {
    public let title: String
    public let rows: [ReportRow]
    public let paragraphs: [String]
    /// Floor sketch to draw next to the section (room details).
    public let shape: FloorShape?
    public let slopes: [Slope]
    /// How the room was measured, e.g. "Gemessen: LiDAR-Scan mit RoomPlan".
    public let method: String?
    /// Aufmaß: every wall length, labelled with the letter on the sketch ("Wand a", "4,20 m").
    public let walls: [ReportRow]
    /// Further measurements a reader can check: ceiling height, slope depths.
    public let measurements: [ReportRow]

    public init(title: String, rows: [ReportRow] = [], paragraphs: [String] = [], shape: FloorShape? = nil,
                slopes: [Slope] = [], method: String? = nil, walls: [ReportRow] = [], measurements: [ReportRow] = []) {
        self.title = title
        self.rows = rows
        self.paragraphs = paragraphs
        self.shape = shape
        self.slopes = slopes
        self.method = method
        self.walls = walls
        self.measurements = measurements
    }
}

/// Everything the PDF shows, already worded and formatted. The app only lays it out.
public struct Report: Equatable {
    public let title: String
    public let flatName: String
    public let address: String
    public let dateLine: String
    /// "Aufmaß vom 12.12.2026"
    public let measuredLine: String
    /// "Gemessen von: ______" for a signature on the printout.
    public let signatureLine: String
    public let totalLabel: String
    public let totalValue: String
    public let rangeLine: String
    public let contractLine: String?
    public let deviationLine: String?
    public let verdictTitle: String
    public let verdictText: String
    public let isWarning: Bool
    /// "Kaltmiete laut Vertrag: 590,00 € im Monat", when entered.
    public let rentLine: String?
    /// Possibly overpaid rent; only when the flat is more than 10 % smaller and the Kaltmiete is known.
    public let moneyLine: String?
    public let sections: [ReportSection]
    public let disclaimer: String
}

public enum ReportBuilder {
    public static func make(_ flat: Flat, now: Date) -> Report {
        let r = WoFlV.evaluate(flat)

        var overview: [ReportRow] = r.rooms.enumerated().map { i, rr in
            let room = flat.rooms[i]
            return ReportRow(label: rr.name, detail: "\(room.kind.label) · \(room.source.label) · Grundfläche \(Format.area(rr.grossArea))",
                             share: Format.share(rr.share), value: Format.area(rr.counted), isMuted: rr.counted == 0)
        }
        overview.append(ReportRow(label: "Wohnfläche nach \(r.method.short)", share: "", value: Format.area(r.total), isTotal: true))

        var sections = [ReportSection(title: "Räume", rows: overview)]

        for (i, rr) in r.rooms.enumerated() {
            let room = flat.rooms[i]
            var rows = rr.lines.map { line -> ReportRow in
                let value = line.applied ? (line.label == "Grundfläche" ? Format.area(line.amount) : Format.signedArea(line.amount)) : "–"
                return ReportRow(label: line.label, detail: line.detail, value: value, isMuted: !line.applied)
            }
            rows.append(ReportRow(label: "Angerechnet", share: Format.share(rr.share), value: Format.area(rr.counted), isTotal: true))
            let walls = room.shape.walls.map { ReportRow(label: $0.label, value: Format.length($0.length)) }
            var measurements: [ReportRow] = []
            if let h = room.ceilingHeight {
                measurements.append(ReportRow(label: "Raumhöhe", value: Format.length(h)))
            }
            let numbered = room.slopes.count > 1
            for (j, s) in room.slopes.enumerated() {
                let name = numbered ? "Dachschräge \(j + 1)" : "Dachschräge"
                measurements.append(ReportRow(label: "\(name): Wandlänge", value: Format.length(s.wallLength)))
                measurements.append(ReportRow(label: "\(name): Tiefe unter 2 m Höhe", value: Format.length(s.depthUnder2m)))
                measurements.append(ReportRow(label: "\(name): davon unter 1 m Höhe",
                                              value: Format.length(min(s.depthUnder1m, s.depthUnder2m))))
            }
            let method = room.source == .scan ? "Gemessen: LiDAR-Scan mit RoomPlan" : "Gemessen: von Hand"
            sections.append(ReportSection(title: rr.name, rows: rows, shape: room.shape, slopes: room.slopes,
                                          method: method, walls: walls, measurements: measurements))
        }

        sections.append(ReportSection(title: "So wurde gerechnet", paragraphs: (Wording.otherMethodLine(r).map { ["Zum Vergleich: \($0)"] } ?? [])
                                          + Wording.assumptions(for: r.method)))

        let contractLine = r.contractArea.map { "Laut Mietvertrag: \(Format.area($0))" }
        let deviationLine: String? = {
            guard let d = r.difference, let p = r.percent else { return nil }
            return "Abweichung: \(Format.signedArea(d)) (\(Format.signedPercent(p)))"
        }()
        // Short enough for the summary column; no break between a figure and its unit.
        let range = "Spanne: \(Format.number(r.low)) bis \(Format.area(r.high)) (±\(Format.area(r.tolerance)))"
            .replacingOccurrences(of: " m²", with: "\u{00A0}m²")
        let rentLine = flat.coldRent.flatMap { $0 > 0 ? "Kaltmiete laut Vertrag: \(Format.euro($0)) im Monat" : nil }

        return Report(title: "Wohnflächenberechnung nach \(r.method.short)",
                      flatName: flat.name, address: flat.address,
                      dateLine: "Erstellt am \(Format.date(now)) mit Wohnflächen-Check",
                      measuredLine: "Aufmaß vom \(Format.date(now))",
                      signatureLine: "Gemessen von: ________________________________",
                      totalLabel: "Wohnfläche", totalValue: Format.area(r.total), rangeLine: range,
                      contractLine: contractLine, deviationLine: deviationLine,
                      verdictTitle: r.verdict.title, verdictText: r.verdict.explanation(r), isWarning: r.verdict.isWarning,
                      rentLine: rentLine, moneyLine: r.overpayment?.reportSentence,
                      sections: sections, disclaimer: Wording.disclaimer(for: r.method))
    }

    /// File name without spaces or umlauts, e.g. "Wohnflaeche-Dachgeschoss-Lindenstrasse.pdf".
    public static func fileName(for flat: Flat) -> String {
        let map: [Character: String] = ["ä": "ae", "ö": "oe", "ü": "ue", "Ä": "Ae", "Ö": "Oe", "Ü": "Ue", "ß": "ss"]
        var out = ""
        var lastDash = false
        for ch in flat.name {
            if let m = map[ch] { out += m; lastDash = false }
            else if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch); lastDash = false }
            else if !lastDash && !out.isEmpty { out.append("-"); lastDash = true }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return "Wohnflaeche" + (out.isEmpty ? "" : "-" + out) + ".pdf"
    }
}
