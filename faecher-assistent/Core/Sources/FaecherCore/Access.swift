import Foundation

/// How the app makes money, in phases (Max, 21 Dec 2026): launch free with no price anywhere in the app; later about
/// €9.99 per school year, for AI answers only. Deadlines, import, widget, reminders, notes, grades and the notes search
/// stay free in every phase. Moving to the next phase is one line (`AccessPolicy.current`), shipped in an update,
/// together with the purchase screen and the App Store product (checklist in the release pack).
public enum SalesPhase: String, Codable, Sendable {
    /// Now: everything open. No price, no pass, no purchase screen, nothing counted.
    case launchFree
    /// Later: AI answers need the school-year pass; a few free AI answers a day so everyone can try them.
    case schoolYearPass
}

/// The school-year pass as StoreKit reports it. Never saved in faecher.json: StoreKit's transactions are the record,
/// so restoring and other devices work from there.
public struct SchoolYearPass: Equatable, Sendable {
    public var purchased: Date
    public var expires: Date

    public init(purchased: Date, expires: Date) {
        self.purchased = purchased
        self.expires = expires
    }

    /// Proposal (release pack, 22 Dec): a pass that runs 12 months from the purchase and does not renew by itself
    /// (StoreKit "non-renewing subscription": the app works out the end, from here). With an auto-renewing yearly
    /// subscription instead, take StoreKit's own `expirationDate` and skip this.
    public static func twelveMonths(from purchased: Date, calendar: Calendar = Schedule.germanCalendar()) -> SchoolYearPass {
        let end = calendar.date(byAdding: .month, value: 12, to: purchased) ?? purchased.addingTimeInterval(365 * 86_400)
        return SchoolYearPass(purchased: purchased, expires: end)
    }

    /// The pass that counts after several purchases. One bought while another still runs starts when that one ends,
    /// so buying early never loses months.
    public static func from(purchases: [Date], calendar: Calendar = Schedule.germanCalendar()) -> SchoolYearPass? {
        var current: SchoolYearPass?
        for bought in purchases.sorted() {
            let start = max(bought, current?.expires ?? bought)
            let next = twelveMonths(from: start, calendar: calendar)
            current = SchoolYearPass(purchased: bought, expires: next.expires)
        }
        return current
    }

    public func isActive(at now: Date) -> Bool { now < expires }
}

/// What a build allows and shows. The app reads `AccessPolicy.current` only.
public struct AccessPolicy: Equatable, Sendable {
    public var phase: SalesPhase
    /// Pass phase only: free AI answers per day without a pass (the 16 Dec release pack suggested 3).
    public var freeAIAnswersPerDay: Int
    /// Max's answer of 21 Dec ("AI answers only") counts Apple's on-device answers as AI answers. False keeps them free
    /// for everyone; the pass would then only pay for a cloud model on older iPhones.
    public var passCoversOnDeviceAnswers: Bool

    public init(phase: SalesPhase, freeAIAnswersPerDay: Int = 3, passCoversOnDeviceAnswers: Bool = true) {
        self.phase = phase
        self.freeAIAnswersPerDay = freeAIAnswersPerDay
        self.passCoversOnDeviceAnswers = passCoversOnDeviceAnswers
    }

    /// The policy this build ships with: launch, free, no price shown.
    public static let current = AccessPolicy(phase: .launchFree)

    /// The product to create in App Store Connect when the pass phase starts (not before).
    public static let passProductID = "de.maxkoch.faecher.schuljahr"

    /// A price, the pass or a purchase screen may appear in the app only in the pass phase. `AccessTests` checks the
    /// app's texts for price words while this is false.
    public var showsPrice: Bool { phase == .schoolYearPass }

    public enum AIAccess: Equatable, Sendable {
        /// No limit: launch phase, an active pass, or AI answers not behind the pass.
        case open
        /// Pass phase without a pass: this many free AI answers left today.
        case freeTries(left: Int)
        /// Pass phase without a pass, today's free AI answers used up: the notes search answers.
        case locked
    }

    /// Whether Apple's on-device model may answer right now.
    public func onDeviceAccess(pass: SchoolYearPass?, allowance: DailyAllowance, now: Date,
                               calendar: Calendar = Schedule.germanCalendar()) -> AIAccess {
        guard phase == .schoolYearPass, passCoversOnDeviceAnswers else { return .open }
        if let pass, pass.isActive(at: now) { return .open }
        var free = allowance
        free.limit = freeAIAnswersPerDay
        let left = free.remaining(now: now, calendar: calendar)
        return left > 0 ? .freeTries(left: left) : .locked
    }

    /// Counts one free AI answer. Call only for an answer the model actually wrote (a fallback to the search is free).
    /// Changes nothing unless the access was `.freeTries`, so in the launch phase nothing is ever counted.
    public func countFreeAnswer(_ allowance: inout DailyAllowance, access: AIAccess, now: Date,
                                calendar: Calendar = Schedule.germanCalendar()) {
        guard case .freeTries = access else { return }
        allowance.limit = freeAIAnswersPerDay
        _ = allowance.consume(now: now, calendar: calendar)
    }
}

/// Who answers in a subject's chat, and how the chat says so. Apple's on-device model is the default wherever it can
/// run (Max, 21 Dec); everywhere else the notes search answers, and the chat says why in plain words.
public enum AnswerMode: Equatable, Sendable {
    /// Apple's on-device model writes the answers. `freeLeft`: free AI answers left today (pass phase without a pass);
    /// nil = no limit.
    case appleModel(freeLeft: Int?)
    /// A strong model on a server, with the student's own key.
    case cloud(CloudModel)
    /// The same, but this month's limit is reached: the search answers.
    case cloudUsedUp(CloudModel)
    /// The notes search answers because the model can't run here, for good or for now.
    case search(because: ModelAvailability)
    /// The student switched Apple Intelligence off in the app.
    case searchByChoice
    /// Pass phase only: no pass and today's free AI answers are used up.
    case searchWithoutPass

    public static func resolve(wantsModel: Bool, availability: ModelAvailability,
                               access: AccessPolicy.AIAccess, cloud: CloudModel? = nil, cloudUsedUp: Bool = false) -> AnswerMode {
        if let cloud { return cloudUsedUp ? .cloudUsedUp(cloud) : .cloud(cloud) }
        // A device that can never run the model gets no switch, whatever the file says (e.g. restored from a newer phone).
        if availability.isPermanent { return .search(because: availability) }
        if !wantsModel { return .searchByChoice }
        if availability != .available { return .search(because: availability) }
        switch access {
        case .open: return .appleModel(freeLeft: nil)
        case let .freeTries(left): return .appleModel(freeLeft: left)
        case .locked: return .searchWithoutPass
        }
    }

    public var usesModel: Bool {
        switch self {
        case .appleModel, .cloud: return true
        default: return false
        }
    }


    /// The dashed notice on top of the chat.
    public func notice(notesCount: Int, switchedOff: Int = 0, everything: Bool = false) -> String {
        let here = everything ? "" : " in diesem Fach"
        let notes = notesCount == 0 ? "deinen Dateien" : notesCount == 1 ? "deiner Datei" : "deinen \(notesCount) Dateien"
        let none = notesCount == 0 ? (switchedOff > 0 ? " Alle Dateien\(here) sind für den Assistenten gesperrt." : " Noch keine Dateien\(here).") : ""
        switch self {
        case let .cloud(m):
            return "\(m.name) antwortet aus \(notes). Dafür gehen der Chat, deine Termine, dein Stundenplan, die Namen der freigegebenen Dateien und der Inhalt derer, die es braucht, an \(m.company)." + (notesCount == 0 ? none : " Rechne Wichtiges nach.")
        case let .cloudUsedUp(m):
            return "Dein Monatslimit für \(m.name) ist erreicht. Bis zum nächsten Monat antwortet die Suche in \(notes), ohne KI."
        case let .appleModel(freeLeft):
            var s = "Beta: Apple Intelligence antwortet aus \(notes), auf deinem Gerät."
                + (notesCount == 0 ? none : " Prüf die genannten Stellen.")
            if let freeLeft {
                s += freeLeft == 1 ? " Heute noch 1 KI-Antwort frei." : " Heute noch \(freeLeft) KI-Antworten frei."
            }
            return s
        case let .search(because):
            guard because.isPermanent else { return because.explanation }
            return "Antworten kommen aus der Suche in \(notes) und Terminen, ohne KI.\(none) \(because.shortReason)"
        case .searchByChoice:
            return "Apple Intelligence ist in der App aus. Antworten kommen aus der Suche in \(notes) und Terminen.\(none)"
        case .searchWithoutPass:
            return "Für heute keine KI-Antworten mehr frei. Bis morgen antwortet die Suche in \(notes) und Terminen."
        }
    }
}

extension ModelAvailability {
    /// One sentence for devices that can never run the model (appended to the search notice).
    public var shortReason: String {
        switch self {
        case .notInThisBuild: return "Diese Version der App hat noch keine KI-Antworten."
        case .systemTooOld: return "KI-Antworten brauchen iOS 26 auf einem Gerät mit Apple Intelligence."
        case .deviceNotEligible: return "KI-Antworten brauchen ein Gerät mit Apple Intelligence (iPhone ab 15 Pro)."
        default: return ""
        }
    }
}
