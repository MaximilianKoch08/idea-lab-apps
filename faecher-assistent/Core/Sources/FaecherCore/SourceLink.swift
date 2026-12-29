import Foundation

/// From the line under an answer ("[2] Folien Analysis, S. 4") back to the file and page it names.
public enum SourceLink {
    public static func find(_ source: String, in notes: [Note]) -> (note: UUID, page: Int?)? {
        var s = Substring(source)
        if s.first == "[", let end = s.firstIndex(of: "]"), s[s.index(after: s.startIndex)..<end].allSatisfy(\.isNumber) {
            s = s[s.index(after: end)...].drop { $0 == " " }
        }
        // The name itself may end in ", S. 4", so the whole line is tried first.
        if let n = notes.first(where: { $0.title == s }) { return (n.id, nil) }
        guard let comma = s.range(of: ", S. ", options: .backwards) else { return nil }
        let digits = s[comma.upperBound...].prefix(while: \.isNumber)
        guard let page = Int(digits), let n = notes.first(where: { $0.title == s[..<comma.lowerBound] }) else { return nil }
        return (n.id, page)
    }
}
