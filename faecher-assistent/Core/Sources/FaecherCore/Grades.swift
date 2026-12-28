import Foundation

/// A half-year of the Oberstufe as a slot: Einführungsphase E1/E2, Qualifikationsphase Q1.1 to Q2.2. Saved under
/// these generic names in every Land; the names shown come from the Land's `HalbjahrScheme` (Q1 in Hessen, 12/1 in
/// Bayern, J1.1 in Baden-Württemberg).
public enum Halbjahr: String, Codable, CaseIterable, Sendable, Comparable {
    case e1 = "E1", e2 = "E2", q11 = "Q1.1", q12 = "Q1.2", q21 = "Q2.1", q22 = "Q2.2"

    /// The generic name. Screens use `AppData.halbjahrScheme.label(_:)` instead.
    public var label: String { rawValue }

    /// Generic names and unambiguous school names (`init(stored:)`) are read; anything else (a newer build, a typo)
    /// falls back to Q1.1 instead of losing the grade. Always written under the generic name.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Halbjahr(stored: raw) ?? .q11
    }

    public static func < (a: Halbjahr, b: Halbjahr) -> Bool {
        let all = Halbjahr.allCases
        return all.firstIndex(of: a)! < all.firstIndex(of: b)!
    }
}

/// What a grade counts as. Klausuren on one side, everything else ("sonstige Mitarbeit") on the other.
public enum GradeKind: String, Codable, CaseIterable, Sendable {
    case klausur, muendlich, sonstige

    public var label: String {
        switch self {
        case .klausur: return "Klausur"
        case .muendlich: return "Mündlich"
        case .sonstige: return "Sonstige"
        }
    }

    /// Klausur counts on the written side; mündlich and sonstige (Referat, Test, Protokoll) together on the other.
    public var isWritten: Bool { self == .klausur }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GradeKind(rawValue: raw) ?? .sonstige
    }
}

/// One mark in Oberstufe points (0 to 15).
public struct Grade: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var subjectID: UUID
    /// Always 0...15: the initialiser and the decoder clamp.
    public var points: Int {
        didSet { if !GradeScale.isValid(points) { points = GradeScale.clamp(points) } }
    }
    public var kind: GradeKind
    /// "Klausur Nr. 2", "Referat Weimarer Republik". May be empty.
    public var title: String
    public var date: Date
    public var halbjahr: Halbjahr

    public init(id: UUID = UUID(), subjectID: UUID, points: Int, kind: GradeKind, title: String = "",
                date: Date, halbjahr: Halbjahr) {
        self.id = id
        self.subjectID = subjectID
        self.points = GradeScale.clamp(points)
        self.kind = kind
        self.title = title
        self.date = date
        self.halbjahr = halbjahr
    }

    enum CodingKeys: String, CodingKey { case id, subjectID, points, kind, title, date, halbjahr }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        subjectID = try c.decode(UUID.self, forKey: .subjectID)
        points = GradeScale.clamp(try c.decode(Int.self, forKey: .points))
        kind = try c.decodeIfPresent(GradeKind.self, forKey: .kind) ?? .sonstige
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        date = try c.decode(Date.self, forKey: .date)
        halbjahr = try c.decodeIfPresent(Halbjahr.self, forKey: .halbjahr) ?? .q11
    }
}

/// Points and school grades in the Oberstufe.
public enum GradeScale {
    public static let range = 0...15

    public static func isValid(_ points: Int) -> Bool { range.contains(points) }

    public static func clamp(_ points: Int) -> Int { min(max(points, range.lowerBound), range.upperBound) }

    /// 15/14/13 = 1+/1/1-, 12/11/10 = 2+/2/2-, 9/8/7 = 3+/3/3-, 6/5/4 = 4+/4/4-, 3/2/1 = 5+/5/5-, 0 = 6.
    public static func note(for points: Int) -> String {
        let p = clamp(points)
        if p == 0 { return "6" }
        let grade = 5 - (p - 1) / 3          // 13...15 → 1, 10...12 → 2, …, 1...3 → 5
        switch (p - 1) % 3 {
        case 2: return "\(grade)+"
        case 0: return "\(grade)-"
        default: return "\(grade)"
        }
    }

    /// Rounds an average to whole points the usual way: from .5 upwards (kaufmännisch), so 7.5 → 8 and
    /// 7.49 → 7. A tiny tolerance keeps 7.4999999 from weighted sums (floating point) at 8 when it really is 7.5.
    public static func round(_ value: Double) -> Int {
        clamp(Int((value + 0.5 + 1e-9).rounded(.down)))
    }

    /// "9,5" (one decimal, German comma), "10" for whole numbers.
    public static func format(_ value: Double) -> String {
        let tenths = Int((value * 10 + 0.5 + 1e-9).rounded(.down))
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10),\(tenths % 10)"
    }
}

/// An average in points: the exact value, the rounded points and the school grade for those points.
public struct GradeAverage: Equatable, Sendable {
    public var exact: Double
    public var points: Int
    public var note: String
    /// How many grades (or, for the overall average, how many subjects) went into it.
    public var count: Int

    public init(exact: Double, count: Int) {
        self.exact = exact
        self.points = GradeScale.round(exact)
        self.note = GradeScale.note(for: points)
        self.count = count
    }
}

/// How Klausuren weigh against mündlich + sonstige in a Halbjahr result. Presets as teachers announce them.
public enum GradeWeighting: String, CaseIterable, Sendable {
    case equal, written2to1, other2to1, written3to1, other3to1, onlyWritten, onlyOther

    /// Share of the Klausuren, 0...1.
    public var writtenShare: Double {
        switch self {
        case .equal: return 0.5
        case .written2to1: return 2.0 / 3.0
        case .other2to1: return 1.0 / 3.0
        case .written3to1: return 0.75
        case .other3to1: return 0.25
        case .onlyWritten: return 1
        case .onlyOther: return 0
        }
    }

    /// "2:1" means Klausuren : mündlich/sonstige.
    public var label: String {
        switch self {
        case .equal: return "1:1"
        case .written2to1: return "2:1"
        case .other2to1: return "1:2"
        case .written3to1: return "3:1"
        case .other3to1: return "1:3"
        case .onlyWritten: return "nur Klausuren"
        case .onlyOther: return "nur mündlich"
        }
    }

    /// The preset closest to a stored share (values saved by other builds may lie in between).
    public static func nearest(to share: Double) -> GradeWeighting {
        allCases.min { abs($0.writtenShare - share) < abs($1.writtenShare - share) } ?? .equal
    }
}

public enum GradeBook {
    /// Default share of Klausuren in a Halbjahr result.
    public static let defaultWrittenShare = 0.5

    /// The Klausur share for a subject, 0...1. `Subject.writtenWeight` is stored as a share (0...1); a value
    /// above 1 is read as percent (test builds stored 50 for 50 %).
    public static func writtenShare(_ s: Subject) -> Double {
        guard let v = s.writtenWeight, v.isFinite else { return defaultWrittenShare }
        return min(max(v > 1 ? v / 100 : v, 0), 1)
    }

    public static func weighting(_ s: Subject) -> GradeWeighting { .nearest(to: writtenShare(s)) }

    /// Average of one subject in one Halbjahr. Klausuren and the rest are averaged separately and weighted
    /// (`writtenShare` for Klausuren). When only one side has grades, that side's average counts alone, also
    /// with "nur Klausuren" or "nur mündlich" (better a number from what is there than none). nil without grades.
    public static func average(_ grades: [Grade], subjectID: UUID, halbjahr: Halbjahr, writtenShare: Double = defaultWrittenShare) -> GradeAverage? {
        let mine = grades.filter { $0.subjectID == subjectID && $0.halbjahr == halbjahr }
        guard !mine.isEmpty else { return nil }
        let (written, other) = sides(mine)
        let w = writtenShare.isFinite ? min(max(writtenShare, 0), 1) : defaultWrittenShare
        let exact: Double
        switch (written, other) {
        case let (a?, b?): exact = w * a + (1 - w) * b
        case let (a?, nil): exact = a
        case let (nil, b?): exact = b
        case (nil, nil): return nil
        }
        return GradeAverage(exact: exact, count: mine.count)
    }

    /// Unrounded mean of the Klausuren and of mündlich + sonstige, each nil when that side has no grades.
    public static func sides(_ grades: [Grade]) -> (written: Double?, other: Double?) {
        func mean(_ g: [Grade]) -> Double? {
            g.isEmpty ? nil : Double(g.reduce(0) { $0 + $1.points }) / Double(g.count)
        }
        return (mean(grades.filter { $0.kind.isWritten }), mean(grades.filter { !$0.kind.isWritten }))
    }

    public static func average(_ data: AppData, subject: Subject, halbjahr: Halbjahr) -> GradeAverage? {
        average(data.grades, subjectID: subject.id, halbjahr: halbjahr, writtenShare: writtenShare(subject))
    }

    /// What the next Klausur has to bring for a Halbjahr result of `goal` points.
    public enum ExamGoal: Equatable, Sendable {
        /// At least this many points (1...15).
        case needs(Int)
        /// Even 0 points are enough.
        case safe
        /// Not with one Klausur: 15 points lead to `best`.
        case outOfReach(best: Int)
    }

    /// Tries the next Klausur with 0 to 15 points on top of the grades entered, same weighting and rounding as the
    /// Halbjahr result. nil when there is nothing to work with (no grades in that Halbjahr) or when a Klausur does
    /// not change the result ("nur mündlich" with mündliche Noten).
    public static func examGoal(_ data: AppData, subject: Subject, halbjahr: Halbjahr, goal: Int) -> ExamGoal? {
        let mine = data.grades.filter { $0.subjectID == subject.id && $0.halbjahr == halbjahr }
        guard !mine.isEmpty else { return nil }
        let share = writtenShare(subject)
        if share == 0, sides(mine).other != nil { return nil }
        func result(_ points: Int) -> Int {
            let next = Grade(subjectID: subject.id, points: points, kind: .klausur, date: Date(timeIntervalSince1970: 0), halbjahr: halbjahr)
            return average(mine + [next], subjectID: subject.id, halbjahr: halbjahr, writtenShare: share)?.points ?? 0
        }
        guard let needed = GradeScale.range.first(where: { result($0) >= goal }) else {
            return .outOfReach(best: result(GradeScale.range.upperBound))
        }
        return needed == 0 ? .safe : .needs(needed)
    }

    /// The answer in one sentence for the "Nächste Klausur" part of a subject's grades.
    public static func examGoalText(_ result: ExamGoal) -> String {
        func points(_ p: Int) -> String { p == 1 ? "1 Punkt" : "\(p) Punkte" }
        switch result {
        case let .needs(p):
            let atLeast = p == GradeScale.range.upperBound ? "" : "mindestens "
            return "Dafür brauchst du \(atLeast)\(points(p)) (Note\u{00A0}\(GradeScale.note(for: p)))."
        case .safe:
            return "Die hast du sicher, egal wie die Klausur läuft."
        case let .outOfReach(best):
            return "Das reicht mit einer Klausur nicht mehr. Mit 15 Punkten kommst du auf \(best)."
        }
    }

    /// Across all subjects with grades in that Halbjahr: the mean of each subject's rounded Halbjahr points
    /// (that is what goes on the report). `count` is the number of subjects. nil when no subject has grades.
    public static func overall(_ data: AppData, halbjahr: Halbjahr) -> GradeAverage? {
        let points = data.subjects.compactMap { average(data, subject: $0, halbjahr: halbjahr)?.points }
        guard !points.isEmpty else { return nil }
        return GradeAverage(exact: Double(points.reduce(0, +)) / Double(points.count), count: points.count)
    }

    /// The Halbjahr the student is in now, as far as the app can tell: the highest one that has grades
    /// (entering an old grade from E2 later does not move it back). nil without any grades.
    public static func currentHalbjahr(_ data: AppData) -> Halbjahr? {
        data.grades.map(\.halbjahr).max()
    }

    /// The Halbjahr to show and to file a new grade under: the current one when there are grades, otherwise
    /// guessed from the date (August to January first half, February to July second half) in the first year of
    /// the Qualifikationsphase, the likeliest year and one every scheme has (Q1 or Q2 in Hessen, 12/1 or 12/2 in
    /// Bayern, J1.1 or J1.2 in Baden-Württemberg). The student can switch.
    public static func suggestedHalbjahr(_ data: AppData, now: Date, calendar: Calendar = Schedule.germanCalendar()) -> Halbjahr {
        if let h = currentHalbjahr(data) { return h }
        let guess: Halbjahr = (2...7).contains(calendar.component(.month, from: now)) ? .q12 : .q11
        return data.halbjahrScheme.halbjahre.contains(guess) ? guess : (data.halbjahrScheme.halbjahre.first ?? guess)
    }

    /// Halbjahre for a picker: the Land's, plus any that already hold grades (filed before the Land was chosen,
    /// e.g. E2 in Bayern) and `selected`, so nothing saved disappears from the menu. School order.
    public static func pickableHalbjahre(_ data: AppData, selected: Halbjahr? = nil) -> [Halbjahr] {
        var all = Set(data.halbjahrScheme.halbjahre).union(data.grades.map(\.halbjahr))
        if let selected { all.insert(selected) }
        return all.sorted()
    }

    /// Date for a new grade in `halbjahr`: today for the current Halbjahr (or a later one); for an earlier one the
    /// newest date already in it, else today moved back half a year per Halbjahr, so date and Halbjahr agree.
    public static func defaultDate(for halbjahr: Halbjahr, in data: AppData, now: Date,
                                   calendar: Calendar = Schedule.germanCalendar()) -> Date {
        let current = suggestedHalbjahr(data, now: now, calendar: calendar)
        guard halbjahr < current else { return now }
        if let newest = data.grades.filter({ $0.halbjahr == halbjahr }).map(\.date).max() { return newest }
        let all = Halbjahr.allCases
        let steps = all.firstIndex(of: current)! - all.firstIndex(of: halbjahr)!
        return calendar.date(byAdding: .month, value: -6 * steps, to: now) ?? now
    }

    /// A new grade for the subject, starting from the points and kind entered last there (10 Punkte,
    /// Klausur the first time), dated to fit the Halbjahr.
    public static func newGrade(for subjectID: UUID, halbjahr: Halbjahr, in data: AppData, now: Date,
                                calendar: Calendar = Schedule.germanCalendar()) -> Grade {
        let last = data.grades.last { $0.subjectID == subjectID }
        return Grade(subjectID: subjectID, points: last?.points ?? 10, kind: last?.kind ?? .klausur,
                     date: defaultDate(for: halbjahr, in: data, now: now, calendar: calendar), halbjahr: halbjahr)
    }

    /// Grades of one subject in one Halbjahr, newest first.
    public static func grades(_ data: AppData, subjectID: UUID, halbjahr: Halbjahr) -> [Grade] {
        data.grades.filter { $0.subjectID == subjectID && $0.halbjahr == halbjahr }.sorted { $0.date > $1.date }
    }

    /// Halbjahre in which the subject has grades, in school order.
    public static func halbjahre(_ data: AppData, subjectID: UUID) -> [Halbjahr] {
        Array(Set(data.grades.filter { $0.subjectID == subjectID }.map(\.halbjahr))).sorted()
    }
}

extension AppData {
    /// Adds or replaces a grade. Rejects points outside 0...15 and grades for a subject that does not exist.
    @discardableResult
    public mutating func upsertGrade(_ g: Grade) -> Bool {
        guard GradeScale.isValid(g.points), subject(g.subjectID) != nil else { return false }
        if let i = grades.firstIndex(where: { $0.id == g.id }) { grades[i] = g } else { grades.append(g) }
        return true
    }

    public mutating func removeGrade(_ id: UUID) {
        grades.removeAll { $0.id == id }
    }
}
