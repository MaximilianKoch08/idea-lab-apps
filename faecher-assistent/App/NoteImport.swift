import SwiftUI
import PhotosUI
import PDFKit
import Vision
import VisionKit
import UniformTypeIdentifiers
import ImageIO
import FaecherCore

/// Text from photos, scans and PDFs, recognised on the device. Nothing leaves the phone and the pictures are not kept.
enum TextRecognizer {
    /// Vision OCR for one image, German and English, accurate level.
    static func recognize(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["de-DE", "en-US"]
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
                try? handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }

    static func recognize(_ image: UIImage) async -> String {
        guard let cg = image.cgImage else { return "" }
        return await recognize(cg, orientation: CGImagePropertyOrientation(image.imageOrientation))
    }

    /// Decodes a photo straight to at most `maxPixel` on the long side, upright. A 48 MP photo never sits in memory whole.
    static func downsampled(_ data: Data, maxPixel: Int = 2400) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// One PDF page as an image for OCR, about 2200 px on the long side.
    static func render(_ page: PDFPage) -> CGImage? {
        autoreleasepool {
            let bounds = page.bounds(for: .mediaBox)
            let scale = min(2.5, 2200 / max(bounds.width, bounds.height, 1))
            return page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox).cgImage
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

/// VisionKit's document camera: straightens pages and takes several in a row.
struct DocumentCamera: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void
        init(onFinish: @escaping ([UIImage]) -> Void) { self.onFinish = onFinish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onFinish([])
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onFinish([])
        }
    }
}

enum NoteImportKind: Hashable {
    case photos, camera, pdf
    /// The PDF itself, as pages to write on.
    case pdfToWrite
}

/// What the import sheet shows: progress while reading, then the editor to check the text.
private enum ImportStep: Identifiable {
    case reading(done: Int, total: Int)
    case check(Note, notice: String?)
    var id: String { "import" }   // one sheet throughout, its content changes
}

/// Adds photo, scan and PDF import to a view. Set `request` to start one. While text is recognised a sheet
/// shows "Seite 3 von 12" with a cancel button, so nothing else can be started or left behind; the recognised
/// text then opens in the same sheet in the note editor for checking before it is saved.
struct NoteImportModifier: ViewModifier {
    @Environment(Store.self) private var store
    let subject: Subject
    @Binding var request: NoteImportKind?
    let now: Date
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showPDF = false
    @State private var writesOnPDF = false
    @State private var newNotebook: Note?
    @State private var showCamera = false
    @State private var step: ImportStep?
    @State private var job: Task<Void, Never>?
    @State private var problem: String?

    static var cameraAvailable: Bool { VNDocumentCameraViewController.isSupported }
    /// Scanned PDF pages read by OCR per import; pages with a text layer are always read.
    static let ocrPageLimit = 20

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, r in
                guard let r else { return }
                request = nil
                guard step == nil, job == nil else { return }
                switch r {
                case .photos: showPhotos = true
                case .camera: showCamera = true
                case .pdf: writesOnPDF = false; showPDF = true
                case .pdfToWrite: writesOnPDF = true; showPDF = true
                }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                start { await fromPhotos(items) }
            }
            .fileImporter(isPresented: $showPDF, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result else { return }
                if writesOnPDF { writeOn(url) } else { start { await fromPDF(url) } }
            }
            .fullScreenCover(item: $newNotebook) { NotebookView(noteID: $0.id) }
            .fullScreenCover(isPresented: $showCamera) {
                DocumentCamera { images in
                    showCamera = false
                    guard !images.isEmpty else { return }
                    start { await fromScans(images) }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $step, onDismiss: { job?.cancel(); job = nil }) { s in
                switch s {
                case .reading(let done, let total):
                    ReadingView(done: done, total: total) { job?.cancel(); job = nil; step = nil }
                        .interactiveDismissDisabled()
                        .presentationDetents([.height(200)])
                case .check(let note, let notice):
                    NoteEditor(note: note, notice: notice)
                }
            }
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    private func writeOn(_ url: URL) {
        Task { @MainActor in
            let raw: Data? = await Task.detached {
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: url)
            }.value
            // The file picker has to be gone before the notebook can open.
            try? await Task.sleep(for: .milliseconds(450))
            if let raw, let n = store.addNotebook(subject: subject.id, pdf: raw, title: url.deletingPathExtension().lastPathComponent) {
                newNotebook = n
            } else {
                problem = "Das PDF ließ sich nicht öffnen. Ist es mit einem Passwort geschützt?"
            }
        }
    }

    private func start(_ work: @escaping @MainActor () async -> Void) {
        guard job == nil else { return }
        job = Task { @MainActor in
            // Let the picker or camera finish closing before the progress sheet appears.
            try? await Task.sleep(for: .milliseconds(450))
            if Task.isCancelled { return }
            step = .reading(done: 0, total: 0)
            await work()
            job = nil
        }
    }

    private func dayLabel() -> String {
        let c = Calendar.current.dateComponents([.day, .month], from: now)
        return "\(c.day ?? 0).\(c.month ?? 0)."
    }

    private func progress(_ done: Int, _ total: Int) {
        if case .reading = step { step = .reading(done: done, total: total) }
    }

    /// One photo at a time, downscaled while decoding, then dropped.
    @MainActor private func fromPhotos(_ items: [PhotosPickerItem]) async {
        var pages: [String] = []
        for (i, item) in items.enumerated() {
            progress(i, items.count)
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let image = await Task.detached { TextRecognizer.downsampled(data) }.value
            if Task.isCancelled { return }
            if let image { pages.append(await TextRecognizer.recognize(image)) }
            if Task.isCancelled { return }
        }
        guard !pages.isEmpty else { fail("Die Fotos ließen sich nicht laden."); return }
        finish(pages: pages, title: "Foto vom " + dayLabel(), source: .photo, notice: nil)
    }

    @MainActor private func fromScans(_ images: [UIImage]) async {
        var pages: [String] = []
        for (i, image) in images.enumerated() {
            progress(i, images.count)
            pages.append(await TextRecognizer.recognize(image))
            if Task.isCancelled { return }
        }
        finish(pages: pages, title: "Scan vom " + dayLabel(), source: .scan, notice: nil)
    }

    /// Opened off the main thread (an iCloud file may download first); scanned pages read by OCR up to the limit.
    @MainActor private func fromPDF(_ url: URL) async {
        let name = url.deletingPathExtension().lastPathComponent
        let doc: PDFDocument? = await Task.detached {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            return (try? Data(contentsOf: url)).flatMap { PDFDocument(data: $0) }
        }.value
        if Task.isCancelled { return }
        guard let doc else { fail("Das ist kein lesbares PDF."); return }
        var pages: [String] = []
        var ocrDone = 0
        var unread: [Int] = []
        for i in 0..<doc.pageCount {
            progress(i, doc.pageCount)
            guard let page = doc.page(at: i) else { pages.append(""); continue }
            let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { pages.append(text); continue }
            guard ocrDone < Self.ocrPageLimit else { pages.append(""); unread.append(i + 1); continue }
            ocrDone += 1
            if let image = TextRecognizer.render(page) {
                pages.append(await TextRecognizer.recognize(image))
            } else {
                pages.append("")
            }
            if Task.isCancelled { return }
        }
        var notice: String?
        if let first = unread.first, let last = unread.last {
            notice = "Nur \(Self.ocrPageLimit) gescannte Seiten pro Import: "
                + (first == last ? "Seite \(first)" : "Seiten \(first)–\(last)")
                + " nicht gelesen. Teil das PDF auf, um sie auch zu übernehmen."
        }
        finish(pages: pages, title: name, source: .pdf, notice: notice)
    }

    @MainActor private func fail(_ message: String) {
        step = nil
        problem = message
    }

    @MainActor private func finish(pages: [String], title: String, source: NoteSource, notice: String?) {
        let cleaned = TextCleanup.clean(pages: pages)
        guard !cleaned.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail(source == .pdf ? "In diesem PDF wurde kein Text gefunden." : "Auf dem Foto wurde kein Text erkannt. Versuch es mit mehr Licht und gerade von oben.")
            return
        }
        guard case .reading = step else { return }   // cancelled meanwhile
        step = .check(Note(subjectID: subject.id, title: title, body: cleaned.text, addedAt: now,
                           source: source, pageCount: pages.count, pageStarts: cleaned.pageStarts), notice: notice)
    }
}

private struct ReadingView: View {
    let done: Int
    let total: Int
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Text wird erkannt").font(.headline)
            if total > 1 {
                ProgressView(value: Double(done), total: Double(total))
                Text("Seite \(min(done + 1, total)) von \(total). Alles bleibt auf dem Gerät.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            } else {
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                Text("Alles bleibt auf dem Gerät.").font(.footnote).foregroundStyle(Palette.muted)
            }
            Button("Abbrechen", role: .cancel, action: cancel)
                .buttonStyle(.bordered)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
