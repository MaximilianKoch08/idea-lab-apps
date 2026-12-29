import PDFKit
import PencilKit
import SwiftUI
import FaecherCore

/// Pictures and PDFs of notebook pages.
enum PageRenderer {
    @MainActor
    static func image(_ page: NotebookPage, note: UUID, ink: InkStore, width: CGFloat, scale: CGFloat) -> UIImage {
        let size = CGSize(width: page.width, height: page.height), z = width / size.width
        var drawing: PKDrawing?
        if case let .drawing(d) = ink.load(page: page.id, note: note) { drawing = d }
        let print = page.pdfPage.flatMap { ink.pdf(note: note)?.page(at: $0) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: size.height * z), format: format).image { r in
            r.cgContext.scaleBy(x: z, y: z)
            draw(page, drawing: drawing, print: print, in: r.cgContext, forPaper: false, inkScale: max(z * scale, 0.5))
        }
    }

    enum ExportProblem: Error { case unreadablePage(Int), failed }

    /// The whole notebook as a PDF file in the temporary folder: paper, PDF, strokes and typed text. Drawn away from
    /// the main thread with its own copy of the PDF.
    @MainActor
    static func pdf(_ note: Note, ink: InkStore) async throws -> URL {
        guard let pages = note.notebook?.pages else { throw ExportProblem.failed }
        var drawings: [PKDrawing] = []
        for (i, p) in pages.enumerated() {
            // Better no PDF than one with a page silently missing its writing.
            guard case let .drawing(d) = ink.load(page: p.id, note: note.id) else { throw ExportProblem.unreadablePage(i + 1) }
            drawings.append(d)
        }
        let source = pages.contains { $0.pdfPage != nil } ? ink.pdfData(note: note.id) : nil
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>\n")
        let name = note.title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((name.isEmpty ? "Heft" : String(name.prefix(80))) + ".pdf")
        let strokes = drawings
        return try await Task.detached(priority: .userInitiated) {
            let document = source.flatMap { PDFDocument(data: $0) }
            let first = CGRect(x: 0, y: 0, width: NotebookPage.a4.width, height: NotebookPage.a4.height)
            try UIGraphicsPDFRenderer(bounds: first).writePDF(to: url) { r in
                for (p, d) in zip(pages, strokes) {
                    autoreleasepool {
                        r.beginPage(withBounds: CGRect(x: 0, y: 0, width: p.width, height: p.height), pageInfo: [:])
                        draw(p, drawing: d, print: p.pdfPage.flatMap { document?.page(at: $0) }, in: r.cgContext, forPaper: true, inkScale: 3)
                    }
                }
            }
            return url
        }.value
    }

    /// Turned pages and cropped ones go through a picture; everything else is drawn as text and lines.
    static func drawsDirectly(_ p: PDFPage) -> Bool { p.rotation == 0 && p.bounds(for: .cropBox).origin == .zero }

    static func drawPDF(_ p: PDFPage, area: CGRect, in c: CGContext) {
        let box = p.bounds(for: .cropBox)
        c.saveGState()
        c.translateBy(x: 0, y: area.height)
        c.scaleBy(x: area.width / box.width, y: -area.height / box.height)
        p.draw(with: .cropBox, to: c)
        c.restoreGState()
    }

    private static func draw(_ page: NotebookPage, drawing: PKDrawing?, print: PDFPage?, in c: CGContext, forPaper: Bool, inkScale: CGFloat) {
        let area = CGRect(x: 0, y: 0, width: page.width, height: page.height)
        c.setFillColor((forPaper ? UIColor.white : PaperView.color).cgColor)
        c.fill(area)
        if let print {
            if forPaper, drawsDirectly(print) {
                drawPDF(print, area: area, in: c)
            } else {
                print.thumbnail(of: CGSize(width: area.width * inkScale, height: area.height * inkScale), for: .cropBox).draw(in: area)
            }
        } else if page.pdfPage == nil {
            PaperView.draw(page.paper, size: area.size, in: c)
        }
        if let drawing, !drawing.strokes.isEmpty {
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                drawing.image(from: area, scale: inkScale).draw(in: area)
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
    let startZoom: CGFloat?

    init(noteID: UUID, startZoom: CGFloat? = nil) {
        self.noteID = noteID
        self.startZoom = startZoom
        // Where the student was last.
        _pageID = State(initialValue: UserDefaults.standard.string(forKey: Self.lastPageKey(noteID)).flatMap(UUID.init(uuidString:)))
    }

    @State private var session = NotebookSession()
    @State private var pageID: UUID?
    @State private var isTyping = false
    @State private var showPages = true
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var showReading = false
    @State private var deletingPage: NotebookPage?
    @State private var export: ExportFile?
    @State private var isExporting = false
    @State private var showGrid = false
    @State private var problem: String?

    /// iPad: 0 until an Apple Pencil touches a page (a finger writes), then 2, only the Pencil writes. 1: chosen in
    /// the menu, both write.
    @AppStorage("heft.finger") private var finger = 0
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var fingerWrites: Bool { !isPad || finger != 2 }

    static func lastPageKey(_ note: UUID) -> String { "heft.seite.\(note.uuidString)" }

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
        .sheet(isPresented: $showGrid) {
            PageGrid(noteID: noteID, pages: pages, current: page?.id) { pageID = $0; showGrid = false }
        }
        .onChange(of: pageID) {
            store.readPendingPages()
            let near = [index - 1, index, index + 1].filter(pages.indices.contains).map { pages[$0].id }
            store.ink.trim(keeping: Set(near))
            if store.canPersist, let pageID { UserDefaults.standard.set(pageID.uuidString, forKey: Self.lastPageKey(noteID)) }
        }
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
                .overlay {
                    if isExporting {
                        ProgressView("PDF wird erstellt …").padding(20).background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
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
            Button { showGrid = true } label: {
                Text("\(note?.title ?? "") · Seite \(index + 1) von \(pages.count)")
                    .font(.footnote).foregroundStyle(Palette.muted).lineLimit(1).monospacedDigit()
            }
            .accessibilityHint("Alle Seiten zeigen")
            Spacer(minLength: 0)
            Button { turn(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 36) }
                .disabled(index + 1 >= pages.count).accessibilityLabel("Nächste Seite")
        }
        .padding(.horizontal, 8)
    }

    private func canvas(_ page: NotebookPage) -> some View {
        PageCanvas(page: page, pdfImage: store.ink.pdfImage(page: page, note: noteID),
                   pdfPage: page.pdfPage.flatMap { store.ink.pdf(note: noteID)?.page(at: $0) }, session: session,
                   load: { store.ink.load(page: page.id, note: noteID) },
                   isTyping: isTyping, canWrite: !store.isReadOnly, fingerWrites: fingerWrites, startZoom: startZoom,
                   onInk: { store.inkChanged($0, page: page.id, note: noteID) },
                   onTexts: { texts in store.editNotebook(noteID) { b in
                       if let i = b.index(of: page.id) { b.pages[i].texts = texts }
                   } },
                   onTurn: { swipe($0) },
                   onPencil: { if isPad, finger == 0 { finger = 2 } })
            .id(page.id)
            .ignoresSafeArea(.container, edges: .bottom)
            .ignoresSafeArea(.keyboard)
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
        ToolbarItem(placement: .principal) {
            if isWide {
                HStack(spacing: 10) {
                    Button { turn(-1) } label: { Image(systemName: "chevron.left") }.disabled(index == 0).accessibilityLabel("Vorige Seite")
                    titleButton
                    Button { turn(1) } label: { Image(systemName: "chevron.right") }.disabled(index + 1 >= pages.count).accessibilityLabel("Nächste Seite")
                }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            // On the iPad the pen palette has its own undo and redo.
            if !isWide || isTyping {
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }.accessibilityLabel("Rückgängig")
            }
            if isWide, isTyping {
                Button { session.redo() } label: { Image(systemName: "arrow.uturn.forward") }.accessibilityLabel("Wiederholen")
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
                Button { share() } label: { Label("Als PDF teilen", systemImage: "square.and.arrow.up") }.disabled(isExporting)
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel("Mehr")
    }

    @ViewBuilder
    private var editItems: some View {
        Section {
            if !isWide {
                Button { session.redo() } label: { Label("Wiederholen", systemImage: "arrow.uturn.forward") }
                Button { newTitle = note?.title ?? ""; renaming = true } label: { Label("Umbenennen", systemImage: "pencil") }
            }
            if let page, page.pdfPage == nil {
                Picker(selection: paper(of: page)) {
                    ForEach(PaperStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: { Label("Papier", systemImage: "squareshape.split.3x3") }
                    .pickerStyle(.menu)
            }
            if isPad {
                Toggle(isOn: Binding(get: { fingerWrites }, set: { finger = $0 ? 1 : 2 })) { Label("Mit dem Finger schreiben", systemImage: "hand.draw") }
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

    /// Swiping on past the last page adds one, but never a second empty one.
    private func swipe(_ step: Int) {
        if step > 0, index + 1 == pages.count, let page, !store.isReadOnly {
            if !store.isEmpty(page, note: noteID) { addPage(nil) }
        } else {
            turn(step)
        }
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
        guard let note, !isExporting else { return }
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                export = ExportFile(url: try await PageRenderer.pdf(note, ink: store.ink))
            } catch PageRenderer.ExportProblem.unreadablePage(let n) {
                problem = "Seite \(n) lässt sich gerade nicht lesen. Damit im PDF nichts fehlt, versuch es später noch einmal."
            } catch {
                problem = "Das PDF ließ sich nicht erstellen. Ist genug Speicher frei?"
            }
        }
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
        let note = store.note(noteID)
        let page = note?.notebook?.pages.first { $0.id == pageID }
        let text = note?.text(ofPage: number - 1) ?? ""
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Daraus antwortet der Assistent, wenn du in „Fragen“ etwas fragst. Die Schrift wird auf deinem Gerät gelesen. Undeutliches kann falsch ankommen, Formeln besonders.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                    if page?.needsReading == true {
                        HStack(spacing: 10) { ProgressView(); Text("Seite wird gelesen …").foregroundStyle(Palette.muted) }
                    } else if !text.isEmpty {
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
        .task { await store.finishReading(atMost: .seconds(20)) }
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

/// All pages at a glance (iPhone, where there is no strip).
private struct PageGrid: View {
    @Environment(\.dismiss) private var dismiss
    let noteID: UUID
    let pages: [NotebookPage]
    let current: UUID?
    let pick: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 20) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { i, p in
                        Button { pick(p.id) } label: { PageThumb(noteID: noteID, page: p, number: i + 1, isCurrent: p.id == current) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(Palette.paper)
            .navigationTitle("Seiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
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
