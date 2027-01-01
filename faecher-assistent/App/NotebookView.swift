import PDFKit
import PencilKit
import SwiftUI
import FaecherCore

/// Pictures and PDFs of notebook pages.
enum PageRenderer {
    /// A small picture of a page for lists, put together away from the main thread: scrolling must not wait for it.
    @MainActor
    static func image(_ page: NotebookPage, note: UUID, ink: InkStore, width: CGFloat, scale: CGFloat, printScale: CGFloat = InkStore.previewScale) async -> UIImage {
        let size = CGSize(width: page.width, height: page.height), z = width / size.width
        let strokes = ink.strokes(page.id, note: note), pictures = pictureSources(page, note: note, ink: ink)
        let print = await ink.print(page, note: note, scale: printScale)
        return await InkPictures.make {
            let drawing = strokes()
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: size.height * z), format: format).image { r in
                r.cgContext.scaleBy(x: z, y: z)
                draw(page, drawing: drawing, print: nil, picture: print, pictures: pictures, in: r.cgContext, forPaper: false, inkScale: max(z * scale, 0.5))
            }
        }
    }

    @MainActor
    private static func pictureSources(_ page: NotebookPage, note: UUID, ink: InkStore) -> [UUID: InkStore.Source] {
        var out: [UUID: InkStore.Source] = [:]
        for p in page.pictures { out[p.id] = ink.source(InkStore.pictureName(p.id), note: note) }
        return out
    }

    enum ExportProblem: Error { case unreadablePage(Int), failed }

    /// The whole notebook as a PDF file in the temporary folder: paper, PDF, pictures, strokes and typed text. Drawn away from
    /// the main thread with its own copy of the PDF.
    @MainActor
    static func pdf(_ note: Note, ink: InkStore) async throws -> URL {
        guard let pages = note.notebook?.pages else { throw ExportProblem.failed }
        var drawings: [PKDrawing] = [], pictures: [UUID: InkStore.Source] = [:]
        for (i, p) in pages.enumerated() {
            // Better no PDF than one with a page silently missing its writing.
            guard case let .drawing(d) = ink.load(page: p.id, note: note.id) else { throw ExportProblem.unreadablePage(i + 1) }
            drawings.append(d)
            pictures.merge(pictureSources(p, note: note.id, ink: ink)) { a, _ in a }
        }
        let source = pages.contains { $0.pdfPage != nil } ? ink.pdfData(note: note.id) : nil
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>\n")
        let name = note.title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((name.isEmpty ? "Heft" : String(name.prefix(80))) + ".pdf")
        let strokes = drawings, photos = pictures
        return try await InkPictures.export {
            let document = source.flatMap { PDFDocument(data: $0) }
            let first = CGRect(x: 0, y: 0, width: NotebookPage.a4.width, height: NotebookPage.a4.height)
            try UIGraphicsPDFRenderer(bounds: first).writePDF(to: url) { r in
                for (p, d) in zip(pages, strokes) {
                    autoreleasepool {
                        r.beginPage(withBounds: CGRect(x: 0, y: 0, width: p.width, height: p.height), pageInfo: [:])
                        draw(p, drawing: d, print: p.pdfPage.flatMap { document?.page(at: $0) }, pictures: photos, in: r.cgContext, forPaper: true, inkScale: 3)
                    }
                }
            }
            return url
        }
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

    private static func draw(_ page: NotebookPage, drawing: PKDrawing?, print: PDFPage?, picture: UIImage? = nil, pictures: [UUID: InkStore.Source], in c: CGContext, forPaper: Bool, inkScale: CGFloat) {
        let area = CGRect(x: 0, y: 0, width: page.width, height: page.height)
        c.setFillColor((forPaper ? UIColor.white : PaperView.color).cgColor)
        c.fill(area)
        if let picture {
            picture.draw(in: area)
        } else if let print {
            if forPaper, drawsDirectly(print) {
                drawPDF(print, area: area, in: c)
            } else {
                print.thumbnail(of: CGSize(width: area.width * inkScale, height: area.height * inkScale), for: .cropBox).draw(in: area)
            }
        } else if page.pdfPage == nil {
            PaperView.draw(page.paper, size: area.size, in: c)
        }
        for p in page.pictures {
            let pixels = Int(max(p.width, p.height) * inkScale)
            guard let image = pictures[p.id]?.data.flatMap({ TextRecognizer.downsampled($0, maxPixel: pixels) }) else { continue }
            c.saveGState()
            c.clip(to: area)
            c.translateBy(x: p.x + p.width / 2, y: p.y + p.height / 2)
            c.rotate(by: CGFloat(p.turns) * .pi / 2)
            let size = p.turns % 2 == 1 ? CGSize(width: p.height, height: p.width) : CGSize(width: p.width, height: p.height)
            UIImage(cgImage: image).draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            c.restoreGState()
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

/// An open notebook: write with the Pencil, scroll through all pages, type and put pictures on them, add paper.
struct NotebookView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.desk) private var desk
    let noteID: UUID
    /// Screenshot scene only.
    let startZoom: CGFloat?

    init(noteID: UUID, startZoom: CGFloat? = nil) {
        self.noteID = noteID
        self.startZoom = startZoom
        // What was searched for, otherwise where the student was last.
        _pageID = State(initialValue: NotebookView.asked[noteID] ?? UserDefaults.standard.string(forKey: Self.lastPageKey(noteID)).flatMap(UUID.init(uuidString:)))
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
    @State private var showSearch = false
    @State private var pictureSource: PictureSource?
    @State private var problem: String?
    @State private var canUndo = false
    @State private var canRedo = false
    @State private var showPenOptions = UserDefaults.standard.string(forKey: "screenshotScene") == "heftstift"

    /// A finger scrolls, unless it was switched to writing (1). 0: never chosen, 2: chosen, or an Apple Pencil was here.
    @AppStorage("heftFinger") private var finger = 0
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var fingerWrites: Bool { finger == 1 }

    /// The page a file is to open on, from a search or a source line.
    @MainActor static var asked: [UUID: UUID] = [:]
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
        .modifier(PictureImport(source: $pictureSource) { insert($0) })
        .sheet(isPresented: $showGrid) {
            PageGrid(noteID: noteID, pages: pages, current: page?.id, actions: pageActions) { go(to: $0); showGrid = false }
        }
        .sheet(isPresented: $showSearch) {
            NotebookSearch(noteID: noteID) { n in
                showSearch = false
                if pages.indices.contains(n - 1) { go(to: pages[n - 1].id) }
            }
        }
        .onChange(of: index, initial: true) { _, i in store.shownPages[noteID] = i + 1 }
        .task(id: pageID) {
            NotebookView.asked[noteID] = nil
            if store.canPersist, let pageID { UserDefaults.standard.set(pageID.uuidString, forKey: Self.lastPageKey(noteID)) }
            // Not while pages are flying past.
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { store.readPendingPages() }
        }
        .onChange(of: store.turnTo) { _, to in
            guard let to, to.note == noteID else { return }
            store.turnTo = nil
            if pages.indices.contains(to.page - 1) { go(to: pages[to.page - 1].id) }
        }
        .onDisappear {
            store.savePending()
            store.removeUnusedPictures(of: noteID)
            store.readPendingPages()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let page {
            VStack(spacing: 0) {
                if isPad, showsPens { penBar }
                HStack(spacing: 0) {
                    if isWide, showPages {
                        PageStrip(noteID: noteID, pages: pages, current: page.id, actions: pageActions) { go(to: $0) }
                        Divider()
                    }
                    VStack(spacing: 0) {
                        if !isWide { pageLine }
                        canvas
                    }
                    .overlay {
                        if isExporting {
                            ProgressView("PDF wird erstellt …").padding(20).background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                // Where the thumb is.
                if !isPad, showsPens { penBar }
            }
        } else {
            ContentUnavailableView("Dieses Heft gibt es nicht mehr", systemImage: "book.closed")
        }
    }

    /// On the iPhone only while somebody writes: reading needs the room.
    private var showsPens: Bool { !store.isReadOnly && (isPad || fingerWrites || isTyping) }

    private var penBar: some View {
        PenBar(isTyping: Binding(get: { isTyping }, set: { on in
            isTyping = on
            // Back to a pen on the iPhone means writing with the finger.
            if !on, !isPad { finger = 1 }
        }), showsOptions: $showPenOptions, isNarrow: !isWide || desk.width < 780, fingerWrites: Binding(get: { fingerWrites }, set: { finger = $0 ? 1 : 2 }),
               // Typed text has an undo of its own, which does not say what it has.
               canUndo: isTyping || canUndo, canRedo: isTyping || canRedo, undo: { session.undo() }, redo: { session.redo() })
    }

    /// Where the bar has no room for the name: iPhone, or two things side by side.
    private var pageLine: some View {
        HStack(spacing: 4) {
            Button { turn(-1) } label: { Image(systemName: "chevron.up").frame(width: 44, height: 36) }
                .disabled(index == 0).accessibilityLabel("Vorige Seite")
            Spacer(minLength: 0)
            Button { showGrid = true } label: {
                Text("\(note?.title ?? "") · Seite \(index + 1) von \(pages.count)")
                    .font(.footnote).foregroundStyle(Palette.muted).lineLimit(1).monospacedDigit()
            }
            .accessibilityHint("Alle Seiten zeigen")
            .disabled(desk.isCovered)
            Spacer(minLength: 0)
            Button { turn(1) } label: { Image(systemName: "chevron.down").frame(width: 44, height: 36) }
                .disabled(index + 1 >= pages.count).accessibilityLabel("Nächste Seite")
        }
        .padding(.horizontal, 8)
    }

    private var canvas: some View {
        NotebookCanvas(noteID: noteID, pages: pages, ink: store.ink, session: session, start: pageID, isTyping: isTyping,
                       canWrite: !store.isReadOnly, fingerWrites: fingerWrites, pen: Pens.shared.kit, hasRuler: Pens.shared.hasRuler, startZoom: startZoom, events: events)
            .id(noteID)
            .ignoresSafeArea(.container, edges: isPad || !showsPens ? .bottom : [])
            .ignoresSafeArea(.keyboard)
            .onAppear { store.openCanvases.add(session) }
            .overlay(alignment: .top) { if finger == 0, !isTyping, !store.isReadOnly { fingerHint } }
    }

    /// Once: what the finger does. Goes when it is answered or a Pencil writes.
    private var fingerHint: some View {
        HStack(spacing: 14) {
            Text(isPad ? "Der Finger blättert, der Apple Pencil schreibt." : "Der Finger blättert.")
            Button { finger = 1 } label: { Text("Mit dem Finger schreiben").fontWeight(.semibold).touchHeight() }
            Button { finger = 2 } label: { Image(systemName: "xmark").frame(width: 44).touchHeight() }.accessibilityLabel("Hinweis schließen")
                .padding(.leading, -14)
        }
        .font(.footnote)
        .padding(.leading, 16)
        .background(Palette.card, in: Capsule())
        .overlay(Capsule().stroke(Palette.rule))
        .padding(.top, 10)
    }

    private var events: NotebookEvents {
        NotebookEvents(
            ink: { store.inkChanged($0, page: $1, note: noteID) },
            texts: { texts, page in store.editNotebook(noteID) { b in if let i = b.index(of: page) { b.pages[i].texts = texts } } },
            pictures: { store.setPictures($0, page: $1, note: noteID) },
            current: { pageID = $0 },
            addPage: { addPage(atEnd: true) },
            pencil: { if isPad, finger == 0 { finger = 2 } },
            options: { if Pens.shared.kit.tool != .lasso { showPenOptions.toggle() } },
            history: { canUndo = $0; canRedo = $1 },
            dropped: { insert($0, page: $1, at: $2) })
    }

    // MARK: Bar

    @ToolbarContentBuilder
    private var bar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            DeskCloseButton()
            if isWide {
                Button { withAnimation { showPages.toggle() } } label: { Image(systemName: "sidebar.left") }
                    .accessibilityLabel(showPages ? "Seitenleiste ausblenden" : "Seitenleiste zeigen")
            }
        }
        ToolbarItem(placement: .principal) {
            if isWide {
                HStack(spacing: 10) {
                    Button { turn(-1) } label: { Image(systemName: "chevron.up") }.disabled(index == 0).accessibilityLabel("Vorige Seite")
                    titleButton
                    Button { turn(1) } label: { Image(systemName: "chevron.down") }.disabled(index + 1 >= pages.count).accessibilityLabel("Nächste Seite")
                }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !isPad {
                Button { finger = fingerWrites ? 2 : 1; isTyping = false } label: {
                    Image(systemName: fingerWrites && !isTyping ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                }
                .accessibilityLabel(fingerWrites ? "Finger schreibt, zum Blättern umschalten" : "Mit dem Finger schreiben")
                .disabled(store.isReadOnly)
            }
            pictureMenu.disabled(store.isReadOnly || desk.isCovered)
            if isWide {
                Button { addPage(atEnd: false) } label: { Image(systemName: "doc.badge.plus") }
                    .accessibilityLabel("Neue Seite einfügen")
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(store.isReadOnly)
            }
            DeskSplitButton()
            DeskAssistantButton()
            moreMenu.disabled(desk.isCovered)
        }
    }

    private var pictureMenu: some View {
        Menu {
            Button { pictureSource = .photos } label: { Label("Foto auswählen", systemImage: "photo.on.rectangle") }
            if FileImport.cameraAvailable {
                Button { pictureSource = .camera } label: { Label("Tafel oder Blatt scannen", systemImage: "doc.viewfinder") }
            }
            Button { paste() } label: { Label("Aus der Zwischenablage", systemImage: "doc.on.clipboard") }
        } label: { Image(systemName: "photo.badge.plus") }
        .accessibilityLabel("Bild einfügen")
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
                Button { showSearch = true } label: { Label("Im Heft suchen", systemImage: "magnifyingglass") }
                    .keyboardShortcut("f", modifiers: .command)
                Button { turn(-1) } label: { Label("Vorige Seite", systemImage: "chevron.up") }
                    .keyboardShortcut(.upArrow, modifiers: .command).disabled(index == 0)
                Button { turn(1) } label: { Label("Nächste Seite", systemImage: "chevron.down") }
                    .keyboardShortcut(.downArrow, modifiers: .command).disabled(index + 1 >= pages.count)
            }
            if !store.isReadOnly { editItems }
            Section {
                Button { session.flush(); showReading = true } label: { Label("Das liest der Assistent", systemImage: "text.viewfinder") }
                Button { share() } label: { Label("Als PDF teilen", systemImage: "square.and.arrow.up") }.disabled(isExporting)
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel("Mehr")
    }

    @ViewBuilder
    private var editItems: some View {
        Section {
            if !isWide {
                Button { addPage(atEnd: false) } label: { Label("Neue Seite einfügen", systemImage: "doc.badge.plus") }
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

    private func go(to page: UUID) {
        pageID = page
        session.show(page)
    }

    private func turn(_ step: Int) {
        let to = index + step
        if pages.indices.contains(to) { go(to: pages[to].id) }
    }

    /// Pages are added, copied and deleted here. The canvas hears of it at once, not with SwiftUI's next round, so it
    /// can scroll to the new page.
    private func changePages(_ change: () -> UUID?) {
        session.flush()
        guard let page = change() else { return }
        session.view?.setPages(pages)
        go(to: page)
    }

    private func addPage(atEnd: Bool) {
        changePages {
            var new: UUID?
            store.editNotebook(noteID) { new = $0.addPage(after: atEnd ? $0.pages.count - 1 : index, paper: nil).id }
            return new
        }
    }

    /// For the small pictures of the pages, on a long press.
    private var pageActions: PageActions? {
        store.isReadOnly ? nil : PageActions(move: { id, steps in
            changePages { store.editNotebook(noteID) { $0.movePage(id, by: steps) }; return id }
        }, duplicate: { id in changePages { store.duplicatePage(id, note: noteID) } }, delete: { p in showGrid = false; deletingPage = p })
    }

    private func duplicate() {
        guard let page else { return }
        changePages { store.duplicatePage(page.id, note: noteID) }
    }

    private func delete(_ page: NotebookPage) {
        changePages {
            let i = pages.firstIndex { $0.id == page.id } ?? 0
            let next = pages.indices.contains(i + 1) ? pages[i + 1].id : (i > 0 ? pages[i - 1].id : nil)
            store.removePage(page.id, note: noteID)
            return next
        }
    }

    // MARK: Pictures

    private func insert(_ data: Data?, page: UUID? = nil, at point: CGPoint? = nil) {
        guard let data else {
            problem = "Das Foto ließ sich nicht laden. Oft liegt es noch in der iCloud: Öffne es einmal in der Fotos-App und versuch es dann noch einmal."
            return
        }
        Task {
            guard let made = await store.storePicture(data, note: noteID) else {
                problem = "Das Bild ließ sich nicht einfügen. Ist genug Speicher frei?"
                return
            }
            isTyping = true
            session.view?.addPicture(made.id, pixels: made.size, page: page, at: point)
        }
    }

    private func paste() {
        guard UIPasteboard.general.hasImages, let data = UIPasteboard.general.image?.jpegData(compressionQuality: 0.9) else {
            problem = "In der Zwischenablage ist kein Bild."
            return
        }
        insert(data)
    }

    private func share() {
        session.flush()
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

/// "Im Heft suchen": the pages with these words.
private struct NotebookSearch: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let noteID: UUID
    let pick: (Int) -> Void
    @State private var query = ""

    var body: some View {
        let found: [SearchHit] = hits
        NavigationStack {
            List { ForEach(found) { h in row(h) } }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .overlay { if found.isEmpty { nothing } }
            .safeAreaInset(edge: .top) { if !query.isEmpty { StillReading(left: store.pagesToRead(in: [noteID])) } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Im Heft suchen")
            .navigationTitle(store.note(noteID)?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .onAppear { store.syncNotebookTexts() }
        // What was written a moment ago has not been read yet.
        .task { store.readPendingPages() }
        .presentationDetents([.medium, .large])
    }

    /// The pages only: that the name fits is no news in the notebook itself.
    private var hits: [SearchHit] {
        guard var note = store.note(noteID) else { return [] }
        note.title = ""
        return FileSearch.hits(query, in: [note], perFile: 200, limit: 200)
    }

    private func row(_ h: SearchHit) -> some View {
        let page: Int = h.page ?? 1
        return Button { pick(page) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Seite \(page)" + (h.isSimilar ? " · ähnlich" : "")).font(.subheadline).bold().foregroundStyle(Palette.ink)
                MarkedText(text: h.snippet, query: query).font(.subheadline).foregroundStyle(Palette.muted)
            }
        }
        .listRowBackground(Palette.card)
    }

    @ViewBuilder
    private var nothing: some View {
        if query.isEmpty {
            Text("Findet getippten und gedruckten Text, Text in Bildern und deine Handschrift.")
                .font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center).padding(32)
        } else {
            ContentUnavailableView.search(text: query)
        }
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
            .confirmationDialog("Seite \((store.note(noteID)?.notebook?.pages.firstIndex { $0.id == deletingPage?.id } ?? pageNumber - 1) + 1) löschen?", isPresented: isDeleting, titleVisibility: .visible, presenting: deletingPage) { p in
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
                    Text((note?.isReadByAssistant == false ? "Dieses Heft ist für den Assistenten gesperrt. Nur die Suche nutzt den Text." : "Daraus antwortet der Assistent, wenn du etwas fragst.")
                         + (store.cloud.readsHandwriting && note?.isReadByAssistant == true ? " Die Schrift liest \(store.cloud.model?.name ?? "dein Gerät")." : " Die Schrift wird auf deinem Gerät gelesen.") + " Undeutliches kann falsch ankommen, Formeln besonders.")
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

/// What can be done with a page from its small picture.
struct PageActions {
    let move: (UUID, _ steps: Int) -> Void
    let duplicate: (UUID) -> Void
    let delete: (NotebookPage) -> Void

    @ViewBuilder
    func menu(_ p: NotebookPage, index: Int, count: Int) -> some View {
        Button { move(p.id, -1) } label: { Label("Eine Seite nach vorn", systemImage: "arrow.up") }.disabled(index == 0)
        Button { move(p.id, 1) } label: { Label("Eine Seite nach hinten", systemImage: "arrow.down") }.disabled(index + 1 == count)
        Button { move(p.id, -count) } label: { Label("Ganz nach vorn", systemImage: "arrow.up.to.line") }.disabled(index == 0)
        Button { move(p.id, count) } label: { Label("Ganz nach hinten", systemImage: "arrow.down.to.line") }.disabled(index + 1 == count)
        Button { duplicate(p.id) } label: { Label("Seite duplizieren", systemImage: "plus.square.on.square") }
        Button(role: .destructive) { delete(p) } label: { Label("Seite löschen", systemImage: "trash") }.disabled(count < 2)
    }
}

/// The pages as small pictures on the left (iPad).
private struct PageStrip: View {
    let noteID: UUID
    let pages: [NotebookPage]
    let current: UUID
    let actions: PageActions?
    let pick: (UUID) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { i, p in
                        Button { pick(p.id) } label: { PageThumb(noteID: noteID, page: p, number: i + 1, isCurrent: p.id == current) }
                            .buttonStyle(.plain)
                            .contextMenu { actions?.menu(p, index: i, count: pages.count) }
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
    let actions: PageActions?
    let pick: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 20) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { i, p in
                        Button { pick(p.id) } label: { PageThumb(noteID: noteID, page: p, number: i + 1, isCurrent: p.id == current) }
                            .buttonStyle(.plain)
                            .contextMenu { actions?.menu(p, index: i, count: pages.count) }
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

    private struct Key: Hashable { var ink: Int; var paper: PaperStyle; var texts: [PageText]; var pictures: [PagePicture] }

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
        .task(id: Key(ink: store.ink.revision(page.id), paper: page.paper, texts: page.texts, pictures: page.pictures)) {
            // Redrawn once the pen rests, not after every stroke.
            if image != nil { try? await Task.sleep(for: .milliseconds(700)) }
            guard !Task.isCancelled else { return }
            image = await PageRenderer.image(page, note: noteID, ink: store.ink, width: 92, scale: 3)
        }
    }
}
