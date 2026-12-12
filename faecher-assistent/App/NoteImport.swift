import SwiftUI
import PhotosUI
import PDFKit
import Vision
import VisionKit
import UniformTypeIdentifiers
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

    /// Text layer of each page; pages without one (scanned PDFs) are rendered and read by OCR, at most `ocrLimit`.
    static func pages(ofPDF data: Data, ocrLimit: Int = 20) async -> [String]? {
        guard let doc = PDFDocument(data: data) else { return nil }
        var out: [String] = []
        var ocrDone = 0
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { out.append(""); continue }
            let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || ocrDone >= ocrLimit {
                out.append(text)
                continue
            }
            ocrDone += 1
            let bounds = page.bounds(for: .mediaBox)
            let scale = min(2.5, 2200 / max(bounds.width, bounds.height, 1))
            let image = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
            out.append(await recognize(image))
        }
        return out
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
}

/// Adds photo, scan and PDF import to a view. Set `request` to start one; the recognised text opens in the
/// note editor for checking before it is saved.
struct NoteImportModifier: ViewModifier {
    let subject: Subject
    @Binding var request: NoteImportKind?
    let now: Date
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showPDF = false
    @State private var showCamera = false
    @State private var working = false
    @State private var draft: Note?
    @State private var problem: String?

    static var cameraAvailable: Bool { VNDocumentCameraViewController.isSupported }

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, r in
                guard let r else { return }
                request = nil
                switch r {
                case .photos: showPhotos = true
                case .camera: showCamera = true
                case .pdf: showPDF = true
                }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                Task { await fromPhotos(items) }
            }
            .fileImporter(isPresented: $showPDF, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                let data = try? Data(contentsOf: url)
                if ok { url.stopAccessingSecurityScopedResource() }
                let name = url.deletingPathExtension().lastPathComponent
                Task { await fromPDF(data, name: name) }
            }
            .fullScreenCover(isPresented: $showCamera) {
                DocumentCamera { images in
                    showCamera = false
                    guard !images.isEmpty else { return }
                    Task { await fromImages(images, source: .scan) }
                }
                .ignoresSafeArea()
            }
            .overlay {
                if working {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Text wird erkannt …").font(.subheadline)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.rule))
                }
            }
            .sheet(item: $draft) { NoteEditor(note: $0) }
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    private func dayLabel() -> String {
        let c = Calendar.current.dateComponents([.day, .month], from: now)
        return "\(c.day ?? 0).\(c.month ?? 0)."
    }

    @MainActor private func fromPhotos(_ items: [PhotosPickerItem]) async {
        working = true
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                images.append(image)
            }
        }
        working = false
        guard !images.isEmpty else { problem = "Die Fotos ließen sich nicht laden."; return }
        await fromImages(images, source: .photo)
    }

    @MainActor private func fromImages(_ images: [UIImage], source: NoteSource) async {
        working = true
        var pages: [String] = []
        for image in images { pages.append(await TextRecognizer.recognize(image)) }
        working = false
        let title = (source == .scan ? "Scan vom " : "Foto vom ") + dayLabel()
        finish(pages: pages, title: title, source: source)
    }

    @MainActor private func fromPDF(_ data: Data?, name: String) async {
        guard let data else { problem = "Die Datei ließ sich nicht öffnen."; return }
        working = true
        let pages = await TextRecognizer.pages(ofPDF: data)
        working = false
        guard let pages else { problem = "Das ist kein lesbares PDF."; return }
        finish(pages: pages, title: name, source: .pdf)
    }

    @MainActor private func finish(pages: [String], title: String, source: NoteSource) {
        let cleaned = TextCleanup.clean(pages: pages)
        guard !cleaned.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            problem = source == .pdf ? "In diesem PDF wurde kein Text gefunden." : "Auf dem Foto wurde kein Text erkannt. Versuch es mit mehr Licht und gerade von oben."
            return
        }
        draft = Note(subjectID: subject.id, title: title, body: cleaned.text, addedAt: now,
                     source: source, pageCount: pages.count, pageStarts: cleaned.pageStarts)
    }
}
