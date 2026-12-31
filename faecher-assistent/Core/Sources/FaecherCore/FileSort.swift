import Foundation

/// What a file is for: pages to write on, text to edit, or an original that is only shown.
public enum FileKind: Int, CaseIterable, Sendable {
    case notebook, sheet, text, original

    public var label: String {
        switch self {
        case .notebook: return "Hefte"
        case .sheet: return "PDFs, Fotos und Scans"
        case .text: return "Notizen"
        case .original: return "Word, PowerPoint und andere"
        }
    }
}

extension Note {
    public var kind: FileKind {
        if source == .file { return .original }
        guard let notebook else { return .text }
        return source == .photo || source == .scan || notebook.pages.contains { $0.pdfPage != nil } ? .sheet : .notebook
    }
}

/// The order of a subject's files. The raw values are stored on the device.
public enum FileSort: String, CaseIterable, Sendable {
    case date, name, kind

    public var label: String {
        switch self {
        case .date: return "Datum"
        case .name: return "Name"
        case .kind: return "Typ"
        }
    }

    /// By date the latest first, by name like in Finder ("Blatt 2" before "Blatt 10"), by type with a heading for each.
    public func sections(_ notes: [Note]) -> [(title: String?, notes: [Note])] {
        let latest = notes.sorted { $0.lastTouched > $1.lastTouched }
        switch self {
        case .date: return [(nil, latest)]
        case .name:
            func name(_ n: Note) -> String { n.title.isEmpty ? "Ohne Titel" : n.title }
            return [(nil, latest.enumerated().sorted { a, b in
                let order = name(a.element).compare(name(b.element), options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: Locale(identifier: "de_DE"))
                return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
            }.map(\.element))]
        case .kind:
            return FileKind.allCases.compactMap { k in
                let these = latest.filter { $0.kind == k }
                return these.isEmpty ? nil : (k.label, these)
            }
        }
    }
}
