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

    public init(title: String, rows: [ReportRow] = [], paragraphs: [String] = [], shape: FloorShape? = nil, slopes: [Slope] = []) {
        self.title = title
        self.rows = rows
        self.paragraphs = paragraphs
        self.shape = shape
        self.slopes = slopes
    }
}

/// Everything the PDF shows, already worded and formatted. The app only lays it out.
public struct Report: Equatable {
    public let title: String
    public let flatName: String
    public let address: String
    public let dateLine: String
    public let totalLabel: String
    public let totalValue: String
    public let rangeLine: String
    public let contractLine: String?
    public let deviationLine: String?
    public let verdictTitle: String
    public let verdictText: String
    public let isWarning: Bool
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
        overview.append(ReportRow(label: "Wohnfläche nach WoFlV", share: "", value: Format.area(r.total), isTotal: true))

        var sections = [ReportSection(title: "Räume", rows: overview)]

        for (i, rr) in r.rooms.enumerated() {
            let room = flat.rooms[i]
            var rows = rr.lines.map { line -> ReportRow in
                let value = line.applied ? (line.label == "Grundfläche" ? Format.area(line.amount) : Format.signedArea(line.amount)) : "–"
                return ReportRow(label: line.label, detail: line.detail, value: value, isMuted: !line.applied)
            }
            rows.append(ReportRow(label: "Angerechnet", share: Format.share(rr.share), value: Format.area(rr.counted), isTotal: true))
            var paragraphs: [String] = []
            if let h = room.ceilingHeight, h >= WoFlV.fullHeight {
                paragraphs.append("Raumhöhe \(Format.length(h)).")
            }
            for s in room.slopes {
                paragraphs.append("Dachschräge entlang \(Format.length(s.wallLength)) Wand: unter 2 m Höhe auf "
                    + "\(Format.length(s.depthUnder2m)) Tiefe, davon unter 1 m auf \(Format.length(min(s.depthUnder1m, s.depthUnder2m))).")
            }
            sections.append(ReportSection(title: rr.name, rows: rows, paragraphs: paragraphs, shape: room.shape, slopes: room.slopes))
        }

        sections.append(ReportSection(title: "So wurde gerechnet", paragraphs: Wording.assumptions))

        let contractLine = r.contractArea.map { "Laut Mietvertrag: \(Format.area($0))" }
        let deviationLine: String? = {
            guard let d = r.difference, let p = r.percent else { return nil }
            return "Abweichung: \(Format.signedArea(d)) (\(Format.signedPercent(p)))"
        }()
        let range = "Spanne mit Messgenauigkeit: \(Format.number(r.low)) bis \(Format.area(r.high)) (±\(Format.area(r.tolerance)))"

        return Report(title: "Wohnflächenberechnung nach WoFlV",
                      flatName: flat.name, address: flat.address,
                      dateLine: "Erstellt am \(Format.date(now)) mit Wohnflächen-Check",
                      totalLabel: "Wohnfläche", totalValue: Format.area(r.total), rangeLine: range,
                      contractLine: contractLine, deviationLine: deviationLine,
                      verdictTitle: r.verdict.title, verdictText: r.verdict.explanation(r), isWarning: r.verdict.isWarning,
                      sections: sections, disclaimer: Wording.disclaimer)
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
