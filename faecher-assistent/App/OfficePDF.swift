import PDFKit
import UIKit
import WebKit

/// Turns a Word file into A4 pages to write on, on the device: the system's web view can show it, and what it shows
/// can be printed into a PDF.
@MainActor
final class OfficePDF: NSObject, WKNavigationDelegate {
    static let types: Set<String> = ["docx", "doc", "rtf"]

    private var loaded: CheckedContinuation<Bool, Never>?

    /// What went wrong last, for the self-test.
    private(set) static var problem = ""

    /// nil when the system can't show the file. The web view's process sometimes takes long to start or dies at the
    /// start: then once more.
    static func make(from url: URL) async -> Data? {
        problem = ""
        for _ in 0..<2 { if let pdf = await attempt(url) { return pdf } }
        return nil
    }

    private static func attempt(_ url: URL) async -> Data? {
        let maker = OfficePDF(), page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let view = WKWebView(frame: page)
        view.navigationDelegate = maker
        // Behind everything, but in the window: the system slows down web views that are nowhere.
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.insertSubview(view, at: 0)
        defer { view.removeFromSuperview() }
        let ok = await withCheckedContinuation { c in
            maker.loaded = c
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            Task { try? await Task.sleep(for: .seconds(40)); maker.finish(false, "timeout") }
        }
        guard ok else { return nil }
        try? await Task.sleep(for: .milliseconds(300))   // pictures in the file
        let printer = Paper(page)
        printer.addPrintFormatter(view.viewPrintFormatter(), startingAtPageAt: 0)
        let count = printer.numberOfPages
        guard count > 0 else { problem += "no pages; "; return nil }
        let pdf = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            printer.prepare(forDrawingPages: NSRange(location: 0, length: count))
            for i in 0..<count {
                context.beginPage()
                printer.drawPage(at: i, in: page)
            }
        }
        return withoutEmptyEnd(pdf)
    }

    /// The file's own lower margin can spill over onto a page with nothing on it.
    private static func withoutEmptyEnd(_ pdf: Data) -> Data {
        guard let doc = PDFDocument(data: pdf) else { return pdf }
        let before = doc.pageCount
        while doc.pageCount > 1, let last = doc.page(at: doc.pageCount - 1), isWhite(last) { doc.removePage(at: doc.pageCount - 1) }
        return doc.pageCount == before ? pdf : doc.dataRepresentation() ?? pdf
    }

    private static func isWhite(_ page: PDFPage) -> Bool {
        let w = 298, h = 421
        guard let image = page.thumbnail(of: CGSize(width: w, height: h), for: .mediaBox).cgImage,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = c.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<w * h).allSatisfy { bytes[$0] > 240 }
    }

    private func finish(_ ok: Bool, _ why: String = "") {
        guard loaded != nil else { return }
        if !ok { OfficePDF.problem += why + "; " }
        loaded?.resume(returning: ok)
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(false, "\(error)") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(false, "\(error)") }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false, "web process ended") }

    private final class Paper: UIPrintPageRenderer {
        private let page: CGRect
        init(_ page: CGRect) { self.page = page; super.init() }
        override var paperRect: CGRect { page }
        /// The file brings its own margins left and right, but not at every page break.
        override var printableRect: CGRect { page.insetBy(dx: 0, dy: 40) }
    }
}
