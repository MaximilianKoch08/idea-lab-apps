import SwiftUI
import PhotosUI
import PDFKit
import Vision
import VisionKit
import UniformTypeIdentifiers
import ImageIO
import FaecherCore

/// Text from photos, scans and PDFs, recognised on the device. Nothing leaves the phone.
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

    /// Handwriting is often ambiguous: the best reading, and what else it could say, for the search. The second round goes
    /// without the dictionary, which likes to turn names and formulas into words.
    static func readings(_ image: CGImage) async -> (best: String, guesses: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                func round(corrected: Bool) -> [[String]] {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.recognitionLanguages = ["de-DE", "en-US"]
                    request.usesLanguageCorrection = corrected
                    try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    return (request.results ?? []).map { $0.topCandidates(4).map(\.string) }
                }
                let first = round(corrected: true), second = round(corrected: false)
                let best = first.compactMap(\.first)
                var known = Set(best), others: [String] = []
                for g in first.flatMap({ $0.dropFirst() }) + second.flatMap({ $0.prefix(3) }) where known.insert(g).inserted { others.append(g) }
                continuation.resume(returning: (best.joined(separator: "\n"), others.joined(separator: "\n")))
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

enum FileImportKind: Hashable { case files, photos, camera }

/// Adding files to a subject: chosen in Files, photos, scanned, or dragged in. One way for every type.
struct FileImport: ViewModifier {
    @Environment(Store.self) private var store
    let subject: Subject
    @Binding var request: FileImportKind?
    /// Dragged in.
    @Binding var incoming: [URL]
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var progress: (done: Int, total: Int)?
    @State private var problem: String?

    static var cameraAvailable: Bool { VNDocumentCameraViewController.isSupported }

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, r in
                guard let r else { return }
                request = nil
                switch r {
                case .files: showFiles = true
                case .photos: showPhotos = true
                case .camera: showCamera = true
                }
            }
            .onChange(of: incoming) { _, urls in
                guard !urls.isEmpty else { return }
                incoming = []
                Task { await add(urls) }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                Task { await add(urls) }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 30, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                Task { await add(items) }
            }
            .fullScreenCover(isPresented: $showCamera) {
                DocumentCamera { images in
                    showCamera = false
                    guard !images.isEmpty else { return }
                    Task {
                        progress = (0, 1)
                        let pages = await Task.detached { images.compactMap { $0.jpegData(compressionQuality: 0.85) } }.value
                        await finish(pages, title: "Scan vom " + store.dayLabel, source: .scan)
                    }
                }
                .ignoresSafeArea()
            }
            .overlay {
                if let progress {
                    ProgressView(progress.total > 1 ? "\(min(progress.done + 1, progress.total)) von \(progress.total) wird hinzugefügt …" : "Wird hinzugefügt …")
                        .padding(20)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.15), radius: 12)
                }
            }
            .alert("Dateien", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
    }

    @MainActor private func add(_ urls: [URL]) async {
        var last: Note?, failed: [String] = []
        for (i, url) in urls.enumerated() {
            progress = (i, urls.count)
            switch await store.addFile(url, subject: subject.id) {
            case .added(let n): last = n
            case .problem(let p): failed.append(p)
            }
        }
        progress = nil
        if !failed.isEmpty { problem = failed.joined(separator: "\n") }
        else if urls.count == 1, let last { await open(last) }
    }

    /// Photos chosen together become one file with a page each.
    @MainActor private func add(_ items: [PhotosPickerItem]) async {
        var pages: [Data] = []
        for (i, item) in items.enumerated() {
            progress = (i, items.count)
            if let data = try? await item.loadTransferable(type: Data.self) { pages.append(data) }
        }
        guard !pages.isEmpty else { progress = nil; problem = "Die Fotos ließen sich nicht laden. Sind sie noch in der iCloud?"; return }
        if pages.count < items.count { problem = missing(items.count - pages.count, of: items.count) }
        await finish(pages, title: (pages.count == 1 ? "Foto vom " : "Fotos vom ") + store.dayLabel, source: .photo)
    }

    private func missing(_ n: Int, of all: Int) -> String {
        "\(n) von \(all) Fotos \(n == 1 ? "fehlt: Es ließ" : "fehlen: Sie ließen") sich nicht laden. Oft liegen sie noch in der iCloud. Öffne sie einmal in der Fotos-App und füge sie dann hinzu."
    }

    @MainActor private func finish(_ pages: [Data], title: String, source: NoteSource) async {
        let new = await store.addPhotos(pages, subject: subject.id, title: title, source: source)
        progress = nil
        if let new {
            // Hidden behind the open file nobody would read which photos are missing.
            if problem == nil { await open(new) }
        } else { problem = "Das ließ sich nicht hinzufügen. Ist genug Speicher frei?" }
    }

    /// The picker has to be gone before the file can open.
    @MainActor private func open(_ n: Note) async {
        try? await Task.sleep(for: .milliseconds(450))
        store.open(n)
    }
}

/// A photo for a page of the open notebook.
enum PictureSource: Hashable { case photos, camera }

struct PictureImport: ViewModifier {
    @Binding var source: PictureSource?
    let insert: (Data?) -> Void
    @State private var item: PhotosPickerItem?

    private func shown(_ s: PictureSource) -> Binding<Bool> {
        Binding(get: { source == s }, set: { if !$0, source == s { source = nil } })
    }

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: shown(.photos), selection: $item, matching: .images)
            .onChange(of: item) { _, new in
                guard let new else { return }
                item = nil
                Task { @MainActor in insert(try? await new.loadTransferable(type: Data.self)) }
            }
            .fullScreenCover(isPresented: shown(.camera)) {
                DocumentCamera { images in
                    source = nil
                    for i in images { if let data = i.jpegData(compressionQuality: 0.9) { insert(data) } }
                }
                .ignoresSafeArea()
            }
    }
}

// MARK: What becomes of a file

extension Store {
    enum Added { case added(Note), problem(String) }

    var dayLabel: String {
        let c = Calendar.current.dateComponents([.day, .month], from: now)
        return "\(c.day ?? 0).\(c.month ?? 0)."
    }

    /// PDFs and pictures become pages to write on, plain text a note to edit, everything else is kept as it is with
    /// the text the app can read out of it.
    /// From Moodle (`course`) a PDF with a password is kept as it is: it can be opened with it.
    func addFile(_ url: URL, subject: UUID, title given: String? = nil, course: Int? = nil) async -> Added {
        let name = given ?? url.lastPathComponent, title = given ?? url.deletingPathExtension().lastPathComponent
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        let raw: Data? = await Task.detached(priority: .userInitiated) {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 300_000_000 else { return nil }
            return try? Data(contentsOf: url)
        }.value
        guard let raw else { return .problem("„\(name)“ ließ sich nicht laden oder ist größer als 300 MB.") }
        guard data.subject(subject) != nil, !isReadOnly else { return .problem("Das Fach gibt es nicht mehr.") }
        if type.conforms(to: .pdf) {
            if let n = addNotebook(subject: subject, pdf: raw, title: title, course: course) { return .added(n) }
            if course == nil { return .problem("„\(name)“ ließ sich nicht öffnen. Ist es mit einem Passwort geschützt?") }
        }
        if type.conforms(to: .image) {
            if let n = await addPhotos([raw], subject: subject, title: title, source: .photo, course: course) { return .added(n) }
            return .problem("„\(name)“ ist kein Bild, das die App kennt.")
        }
        if type.conforms(to: .plainText), raw.count < 2_000_000, let text = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) {
            var n = Note(subjectID: subject, title: title, body: text.replacingOccurrences(of: "\r\n", with: "\n"), addedAt: now, source: .typed)
            n.moodleCourse = course
            upsert(n)
            return .added(n)
        }
        let pages = await Task.detached(priority: .userInitiated) { FileText.read(raw, type: type, ext: url.pathExtension.lowercased()) }.value
        let read = TextCleanup.clean(pages: pages, headers: false)
        var n = Note(subjectID: subject, title: title, body: read.text, addedAt: now, source: .file,
                     pageCount: pages.count > 1 ? pages.count : nil, pageStarts: pages.count > 1 ? read.pageStarts : nil)
        n.moodleCourse = course
        n.fileName = "original." + (url.pathExtension.isEmpty ? "dat" : url.pathExtension.lowercased())
        do { try ink.setFile(raw, name: n.fileName!, note: n.id, persist: canPersist) } catch { return .problem("„\(name)“ ließ sich nicht speichern. Ist genug Speicher frei?") }
        upsert(n)
        return .added(n)
    }

    /// Photos and scans as a PDF with a page each: to write on, and the text in them is read like in any scanned PDF.
    func addPhotos(_ photos: [Data], subject: UUID, title: String, source: NoteSource, course: Int? = nil) async -> Note? {
        let pdf: Data? = await Task.detached(priority: .userInitiated) {
            var sizes: [CGSize] = [], images: [Data] = []
            for p in photos {
                autoreleasepool {
                    // JPEG goes into the PDF as it is, a decoded picture would make it ten times as big.
                    guard let small = TextRecognizer.downsampled(p), let jpg = UIImage(cgImage: small).jpegData(compressionQuality: 0.8) else { return }
                    sizes.append(CGSize(width: 595, height: 595 * CGFloat(small.height) / CGFloat(max(small.width, 1))))
                    images.append(jpg)
                }
            }
            guard !images.isEmpty else { return nil }
            return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: sizes[0])).pdfData { r in
                for (size, jpg) in zip(sizes, images) {
                    autoreleasepool {
                        r.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                        UIImage(data: jpg)?.draw(in: CGRect(origin: .zero, size: size))
                    }
                }
            }
        }.value
        return pdf.flatMap { addNotebook(subject: subject, pdf: $0, title: title, source: source, course: course) }
    }
}

/// Text out of files iOS can show but not hand out as text.
enum FileText {
    static func read(_ data: Data, type: UTType, ext: String) -> [String] {
        if ["docx", "docm", "pptx", "pptm"].contains(ext) {
            return OfficeText.pages(data) { packed, _ in try? (packed as NSData).decompressed(using: .zlib) as Data } ?? []
        }
        if type.conforms(to: .rtf) {
            let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
            return text.map { [$0.string] } ?? []
        }
        return []
    }
}
