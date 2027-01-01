import Foundation

/// The way through a login page, for finding mistakes: which server, which step, what came back. Never what was typed,
/// no cookie, and of an address only what says where one is.
public struct LoginTrace: Sendable {
    public private(set) var lines: [String] = []
    private let clock: DateFormatter

    public init(timeZone: TimeZone = .current) {
        clock = DateFormatter()
        clock.locale = Locale(identifier: "de_DE")
        clock.timeZone = timeZone
        clock.dateFormat = "HH:mm:ss"
    }

    public var text: String { lines.joined(separator: "\n") }

    public mutating func note(_ what: String, at now: Date = .now) {
        NSLog("%@", ("MOODLELOG trace " + what) as NSString)
        lines.append(clock.string(from: now) + " " + what)
        if lines.count > 24 { lines.removeFirst(lines.count - 24) }
    }

    /// "POST login.tum.de …/SSO e1s2"
    public static func place(_ url: URL?, method: String? = nil) -> String {
        guard let url else { return "?" }
        // "SSO;jsessionid=…", and some servers put whole keys into the path.
        let last = url.path.split(separator: "/").last.map { String($0.prefix { $0 != ";" }) } ?? ""
        let path = "/" + (last.count > 24 || last.count > 12 && last.contains(where: \.isNumber) ? "…" : last)
        let step = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "execution" }?.value
        // A step is called "e1s2". Anything longer could be a secret of another kind of server.
        let short = step.flatMap { $0.range(of: "^e[0-9]{1,4}s[0-9]{1,4}$", options: .regularExpression) == nil ? nil : " " + $0 } ?? ""
        return [method, (url.host ?? "") + path + short].compactMap { $0 }.joined(separator: " ")
    }

    /// Login servers say that their session is gone in their own words, and from there no way leads on.
    public static func isDeadEnd(_ headings: String) -> Bool {
        let t = headings.lowercased()
        return ["ungültige anfrage", "invalid request", "stale request", "veraltete anfrage", "abgelaufene anfrage", "sitzung abgelaufen", "sitzung ist abgelaufen",
                "session expired", "session has expired", "cookies required", "cookies erforderlich", "opensaml::", "shibsp::"].contains { t.contains($0) }
    }
}
