import UIKit
import WebKit

/// Turns a Word file into A4 pages to write on, on the device: the system's web view can show it, and what it shows
/// can be printed into a PDF.
@MainActor
final class OfficePDF: NSObject, WKNavigationDelegate {
    static let types: Set<String> = ["docx", "doc", "rtf"]

    private var loaded: CheckedContinuation<Bool, Never>?

    /// nil when the system can't show the file.
    static func make(from url: URL) async -> Data? {
        let maker = OfficePDF(), page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let view = WKWebView(frame: page)
        view.navigationDelegate = maker
        let ok = await withCheckedContinuation { c in
            maker.loaded = c
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            Task { try? await Task.sleep(for: .seconds(30)); maker.finish(false) }
        }
        guard ok else { return nil }
        try? await Task.sleep(for: .milliseconds(300))   // pictures in the file
        let printer = Paper(page)
        printer.addPrintFormatter(view.viewPrintFormatter(), startingAtPageAt: 0)
        let count = printer.numberOfPages
        guard count > 0 else { return nil }
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            printer.prepare(forDrawingPages: NSRange(location: 0, length: count))
            for i in 0..<count {
                context.beginPage()
                printer.drawPage(at: i, in: page)
            }
        }
    }

    private func finish(_ ok: Bool) {
        loaded?.resume(returning: ok)
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(false) }

    private final class Paper: UIPrintPageRenderer {
        private let page: CGRect
        init(_ page: CGRect) { self.page = page; super.init() }
        override var paperRect: CGRect { page }
        override var printableRect: CGRect { page.insetBy(dx: 36, dy: 40) }
    }
}
