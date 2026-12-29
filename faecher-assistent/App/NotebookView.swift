import PDFKit
import PencilKit
import SwiftUI
import FaecherCore

/// Pictures and PDFs of notebook pages.
@MainActor
enum PageRenderer {
    static func image(_ page: NotebookPage, note: UUID, ink: InkStore, width: CGFloat, scale: CGFloat) -> UIImage {
        let size = CGSize(width: page.width, height: page.height), z = width / size.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: size.height * z), format: format).image { r in
            r.cgContext.scaleBy(x: z, y: z)
            draw(page, note: note, ink: ink, in: r.cgContext, vectorPDF: false, inkScale: max(z * scale, 0.5))
        }
    }

    /// The whole notebook as a PDF file in the temporary folder: paper, PDF, strokes and typed text.
    static func pdf(_ note: Note, ink: InkStore) -> URL? {
        guard let book = note.notebook else { return nil }
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>\n")
        let name = note.title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((name.isEmpty ? "Heft" : String(name.prefix(80))) + ".pdf")
        do {
            try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: NotebookPage.a4.width, height: NotebookPage.a4.height)).writePDF(to: url) { r in
                for p in book.pages {
                    autoreleasepool {
                        r.beginPage(withBounds: CGRect(x: 0, y: 0, width: p.width, height: p.height), pageInfo: [:])
                        draw(p, note: note.id, ink: ink, in: r.cgContext, vectorPDF: true, inkScale: 3)
                    }
                }
            }
            return url
        } catch { return nil }
    }

    private static func draw(_ page: NotebookPage, note: UUID, ink: InkStore, in c: CGContext, vectorPDF: Bool, inkScale: CGFloat) {
        let area = CGRect(x: 0, y: 0, width: page.width, height: page.height)
        c.setFillColor((vectorPDF ? UIColor.white : PaperView.color).cgColor)
        c.fill(area)
        if let index = page.pdfPage, let p = ink.pdf(note: note)?.page(at: index) {
            let box = p.bounds(for: .cropBox)
            if vectorPDF, p.rotation == 0 {
                // The original text and lines, not a picture of them.
                c.saveGState()
                c.translateBy(x: 0, y: area.height)
                c.scaleBy(x: area.width / box.width, y: -area.height / box.height)
                p.draw(with: .cropBox, to: c)
                c.restoreGState()
            } else {
                let px = vectorPDF ? 3 : inkScale
                p.thumbnail(of: CGSize(width: area.width * px, height: area.height * px), for: .cropBox).draw(in: area)
            }
        } else {
            PaperView.draw(page.paper, size: area.size, in: c)
        }
        if case let .drawing(d) = ink.load(page: page.id, note: note), !d.strokes.isEmpty {
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                d.image(from: area, scale: inkScale).draw(in: area)
            }
        }
        for t in page.texts {
            let most = max(page.width - t.x - 6, 40) - 8
            (t.text as NSString).draw(with: CGRect(x: t.x + 4, y: t.y + 3, width: most, height: page.height), options: [.usesLineFragmentOrigin],
                                      attributes: TextBox.attributes(t), context: nil)
        }
    }
}

/// An open notebook: write with the Pencil, type on the page, turn pages, add paper.
struct NotebookView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    let noteID: UUID
    /// Screenshot scene only.
    var startZoom: CGFloat? = nil

    @State private var session = NotebookSession()
    @State private var pageID: UUID?
    @State private var isTyping = false
    @State private var showPages = true
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var showReading = false
    @State private var deletingPage: NotebookPage?
    @State private var export: ExportFile?
    @State private var problem: String?

    private var note: Note? { store.note(noteID) }
    private var pages: [NotebookPage] { note?.notebook?.pages ?? [] }
    private var index: Int { pages.firstIndex { $0.id == pageID } ?? 0 }
    private var page: NotebookPage? { pages.indices.contains(index) ? pages[index] : nil }
    private var isWide: Bool { width == .regular }

    var body: some View {
        NavigationStack {
            content
                .background(Color(uiColor: .secondarySystemBackground).ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { bar }
                .toolbarBackground(.visible, for: .navigationBar)
        }
        .modifier(dialogs)
        .onChange(of: pageID) { store.readPendingPages() }
        .onDisappear {
            store.savePending()
            store.readPendingPages()
            store.ink.trim(keeping: [])
        }
    }

    @ViewBuilder
    private var content: some View {
        if let page {
            HStack(spacing: 0) {
                if isWide, showPages {
                    PageStrip(noteID: noteID, pages: pages, current: page.id) { pageID = $0 }
                    Divider()
                }
                VStack(spacing: 0) {
                    if !isWide { pageLine }
                    canvas(page)
                }
            }
        } else {
            ContentUnavailableView("Dieses Heft gibt es nicht mehr", systemImage: "book.closed")
        }
    }

    /// iPhone: a finger writes there, so it can't turn pages, and the bar has no room for the name.
    private var pageLine: some View {
        HStack(spacing: 4) {
            Button { turn(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 36) }
                .disabled(index == 0).accessibilityLabel("Vorige Seite")
            Spacer(minLength: 0)
            Text("\(note?.title ?? "") · Seite \(index + 1) von \(pages.count)")
                .font(.footnote).foregroundStyle(Palette.muted).lineLimit(1).monospacedDigit()
            Spacer(minLength: 0)
            Button { turn(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 36) }
                .disabled(index + 1 >= pages.count).accessibilityLabel("Nächste Seite")
        }
        .padding(.horizontal, 8)
    }

    private func canvas(_ page: NotebookPage) -> some View {
        PageCanvas(page: page, pdfImage: store.ink.pdfImage(page: page, note: noteID), session: session,
                   load: { store.ink.load(page: page.id, note: noteID) },
                   isTyping: isTyping, canWrite: !store.isReadOnly, startZoom: startZoom,
                   onInk: { store.inkChanged($0, page: page.id, note: noteID) },
                   onTexts: { texts in store.editNotebook(noteID) { b in
                       if let i = b.index(of: page.id) { b.pages[i].texts = texts }
                   } },
                   onTurn: { turn($0) })
            .id(page.id)
            .ignoresSafeArea(.container, edges: .bottom)
            .overlay(alignment: .top) { unreadableNotice(page) }
    }

    @ViewBuilder
    private func unreadableNotice(_ page: NotebookPage) -> some View {
        if case .unreadable = store.ink.load(page: page.id, note: noteID) {
            Text("Diese Seite lässt sich gerade nicht lesen. Damit nichts verloren geht, kannst du hier nicht schreiben. Öffne das Heft später noch einmal.")
                .font(.footnote).foregroundStyle(Palette.alert)
                .padding(12).background(Palette.card, in: RoundedRectangle(cornerRadius: 10)).padding(12)
        }
    }

    // MARK: Bar

    @ToolbarContentBuilder
    private var bar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Fertig") { dismiss() }
                .keyboardShortcut("w", modifiers: .command)
            if isWide {
                Button { withAnimation { showPages.toggle() } } label: { Image(systemName: "sidebar.left") }
                    .accessibilityLabel(showPages ? "Seitenleiste ausblenden" : "Seitenleiste zeigen")
            }
        }
        ToolbarItem(placement: .principal) { if isWide { titleButton } }
        ToolbarItemGroup(placement: .topBarTrailing) {
            // On the iPad the pen palette has its own undo and redo.
            if !isWide || isTyping {
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }.accessibilityLabel("Rückgängig")
            }
            Button { isTyping.toggle() } label: {
                Image(systemName: isTyping ? "pencil.tip.crop.circle" : "character.textbox")
            }
            .accessibilityLabel(isTyping ? "Mit dem Stift schreiben" : "Text tippen")
            .keyboardShortcut("t", modifiers: .command)
            .disabled(store.isReadOnly)
            Button { addPage(nil) } label: { Image(systemName: "doc.badge.plus") }
                .accessibilityLabel("Neue Seite")
                .keyboardShortcut("n", modifiers: .command)
                .disabled(store.isReadOnly)
            moreMenu
        }
    }

    private var titleButton: some View {
        Button {
            newTitle = note?.title ?? ""
            renaming = true
        } label: {
            VStack(spacing: 0) {
                Text(note?.title ?? "").font(.headline).foregroundStyle(Palette.ink).lineLimit(1)
                Text("Seite \(index + 1) von \(pages.count)").font(.caption2).foregroundStyle(Palette.muted).monospacedDigit()
            }
        }
        .accessibilityHint("Heft umbenennen")
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button { turn(-1) } label: { Label("Vorige Seite", systemImage: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: .command).disabled(index == 0)
                Button { turn(1) } label: { Label("Nächste Seite", systemImage: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: .command).disabled(index + 1 >= pages.count)
            }
            if !store.isReadOnly { editItems }
            Section {
                Button { showReading = true } label: { Label("Das liest der Assistent", systemImage: "text.viewfinder") }
                Button { share() } label: { Label("Als PDF teilen", systemImage: "square.and.arrow.up") }
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel("Mehr")
    }

    @ViewBuilder
    private var editItems: some View {
        Section {
            if !isWide {
                Button { newTitle = note?.title ?? ""; renaming = true } label: { Label("Umbenennen", systemImage: "pencil") }
            }
            if let page, page.pdfPage == nil {
                Picker(selection: paper(of: page)) {
                    ForEach(PaperStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: { Label("Papier", systemImage: "squareshape.split.3x3") }
                    .pickerStyle(.menu)
            }
            Button { duplicate() } label: { Label("Seite duplizieren", systemImage: "plus.square.on.square") }
            Button(role: .destructive) { deletingPage = page } label: { Label("Seite löschen", systemImage: "trash") }
                .disabled(pages.count < 2)
        }
    }

    private func paper(of page: NotebookPage) -> Binding<PaperStyle> {
        Binding(get: { page.paper }, set: { new in
            store.editNotebook(noteID) { b in if let i = b.index(of: page.id) { b.pages[i].paper = new } }
        })
    }

    // MARK: Pages

    private func turn(_ step: Int) {
        let to = index + step
        if pages.indices.contains(to) { pageID = pages[to].id }
    }

    private func addPage(_ paper: PaperStyle?) {
        var new: UUID?
        store.editNotebook(noteID) { new = $0.addPage(after: index, paper: paper).id }
        if let new { pageID = new }
    }

    private func duplicate() {
        guard let page else { return }
        if let copy = store.duplicatePage(page.id, note: noteID) { pageID = copy }
    }

    private func delete(_ page: NotebookPage) {
        let i = pages.firstIndex { $0.id == page.id } ?? 0
        let next = pages.indices.contains(i + 1) ? pages[i + 1].id : (i > 0 ? pages[i - 1].id : nil)
        pageID = next
        store.removePage(page.id, note: noteID)
    }

    private func share() {
        guard let note else { return }
        if let url = PageRenderer.pdf(note, ink: store.ink) { export = ExportFile(url: url) } else { problem = "Das PDF ließ sich nicht erstellen." }
    }

    private var dialogs: NotebookDialogs {
        NotebookDialogs(noteID: noteID, page: page, pageNumber: index + 1, renaming: $renaming, newTitle: $newTitle, showReading: $showReading,
                        deletingPage: $deletingPage, export: $export, problem: $problem, delete: delete)
    }
}

struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The notebook's sheets and questions, split from `NotebookView.body` for the type checker.
private struct NotebookDialogs: ViewModifier {
    @Environment(Store.self) private var store
    let noteID: UUID
    let page: NotebookPage?
    let pageNumber: Int
    @Binding var renaming: Bool
    @Binding var newTitle: String
    @Binding var showReading: Bool
    @Binding var deletingPage: NotebookPage?
    @Binding var export: ExportFile?
    @Binding var problem: String?
    let delete: (NotebookPage) -> Void

    func body(content: Content) -> some View {
        content
            .alert("Heft umbenennen", isPresented: $renaming) {
                TextField("Name", text: $newTitle)
                Button("Abbrechen", role: .cancel) {}
                Button("Sichern") { rename() }
            }
            .confirmationDialog("Seite \(pageNumber) löschen?", isPresented: isDeleting, titleVisibility: .visible, presenting: deletingPage) { p in
                Button("Seite löschen", role: .destructive) { delete(p) }
                Button("Abbrechen", role: .cancel) {}
            } message: { _ in Text("Alles, was darauf steht, ist dann weg.") }
            .sheet(isPresented: $showReading) {
                if let page { ReadingSheet(noteID: noteID, pageID: page.id, number: pageNumber) }
            }
            .sheet(item: $export) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
            // The same alert sits on the root view, which this notebook covers.
            .alert("Speichern", isPresented: Binding(get: { store.loadProblem != nil }, set: { if !$0 { store.loadProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.loadProblem ?? "") }
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    private var isDeleting: Binding<Bool> { Binding(get: { deletingPage != nil }, set: { if !$0 { deletingPage = nil } }) }

    private func rename() {
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, var n = store.note(noteID) else { return }
        n.title = t
        store.upsert(n)
    }
}

/// Shows what was recognised on a page, so nobody has to guess what the answers are based on.
private struct ReadingSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let noteID: UUID
    let pageID: UUID
    let number: Int

    var body: some View {
        let page = store.note(noteID)?.notebook?.pages.first { $0.id == pageID }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Daraus antwortet der Assistent, wenn du in „Fragen“ etwas fragst. Die Schrift wird auf deinem Gerät gelesen. Undeutliches kann falsch ankommen, Formeln besonders.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                    if page?.needsReading == true {
                        HStack(spacing: 10) { ProgressView(); Text("Seite wird gelesen …").foregroundStyle(Palette.muted) }
                    } else if let text = page?.readableText, !text.isEmpty {
                        Text(text).textSelection(.enabled).foregroundStyle(Palette.ink)
                    } else {
                        Text("Auf dieser Seite steht noch nichts Lesbares.").foregroundStyle(Palette.muted)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.card)
            .navigationTitle("Seite \(number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .task { store.readPendingPages() }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// The pages as small pictures on the left (iPad).
private struct PageStrip: View {
    let noteID: UUID
    let pages: [NotebookPage]
    let current: UUID
    let pick: (UUID) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { i, p in
                        Button { pick(p.id) } label: { PageThumb(noteID: noteID, page: p, number: i + 1, isCurrent: p.id == current) }
                            .buttonStyle(.plain)
                            .id(p.id)
                    }
                }
                .padding(.vertical, 16)
            }
            .frame(width: 132)
            .background(Palette.paper)
            .onChange(of: current) { withAnimation { proxy.scrollTo(current) } }
        }
    }
}

private struct PageThumb: View {
    @Environment(Store.self) private var store
    let noteID: UUID
    let page: NotebookPage
    let number: Int
    let isCurrent: Bool
    @State private var image: UIImage?

    private struct Key: Hashable { var ink: Int; var paper: PaperStyle; var texts: [PageText] }

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if let image { Image(uiImage: image).resizable() } else { Color(uiColor: PaperView.color) }
            }
            .aspectRatio(page.width / page.height, contentMode: .fit)
            .frame(width: 92)
            .overlay(Rectangle().stroke(isCurrent ? Palette.accent : Palette.rule, lineWidth: isCurrent ? 2 : 1))
            Text("\(number)").font(.caption2.weight(isCurrent ? .bold : .regular)).foregroundStyle(isCurrent ? Palette.accent : Palette.muted)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Seite \(number)")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .task(id: Key(ink: store.ink.revision(page.id), paper: page.paper, texts: page.texts)) {
            // Redrawn once the pen rests, not after every stroke.
            if image != nil { try? await Task.sleep(for: .milliseconds(700)) }
            guard !Task.isCancelled else { return }
            image = PageRenderer.image(page, note: noteID, ink: store.ink, width: 92, scale: 3)
        }
    }
}
