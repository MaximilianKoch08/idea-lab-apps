import SwiftUI
import UIKit
import WebKit
import FaecherCore

/// The school's own login page, in the app's own browser. The address stands above it, so everybody sees where the password goes.
struct MoodleLoginView: View {
    let root: String
    let done: (MoodleLogin?) -> Void
    /// Made once, not with every redraw of the view behind.
    @State private var browser: LoginBrowser?

    var body: some View {
        Group { if let browser { LoginScreen(page: browser, done: done) } else { Palette.paper } }
            .interactiveDismissDisabled()
            .onAppear {
                guard browser == nil else { return }
                let b = LoginBrowser(root: root)
                // Only the closure: with the view it would hold the browser, and the browser it.
                b.onLogin = { [done] in done($0) }
                b.open()
                browser = b
            }
            .onDisappear { browser?.close(); browser = nil }
    }
}

private struct LoginScreen: View {
    let page: LoginBrowser
    let done: (MoodleLogin?) -> Void

    var body: some View {
        NavigationStack {
            WebPage(browser: page)
                .ignoresSafeArea(edges: .bottom)
                .accessibilityHidden(page.isSending || page.problem != nil)
                .overlay(alignment: .top) { if page.progress < 1 { ProgressView(value: page.progress).progressViewStyle(.linear).accessibilityHidden(true) } }
                // Something was sent: nobody has to wonder whether the tap arrived, and tap again.
                .overlay {
                    if page.isSending {
                        ProgressView("Einen Moment …").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16))
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.paper.opacity(0.5)).contentShape(.rect)
                    }
                }
                .overlay { if let p = page.problem { sorry(p).background(Palette.paper) } }
                .onChange(of: page.problem) { _, p in
                    if let p { AccessibilityNotification.Announcement(p == .cutOff ? "Die Anmeldung wurde unterbrochen" : "Das hat nicht geklappt").post() }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { done(nil) } }
                    ToolbarItem(placement: .principal) {
                        Label(page.host.isEmpty ? "Anmelden" : page.host, systemImage: page.isSecure ? "lock.fill" : "lock.open")
                            .labelStyle(.titleAndIcon).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.head)
                            .accessibilityLabel("Anmeldeseite von \(page.host)")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { page.restart() } label: { Image(systemName: "arrow.counterclockwise") }.accessibilityLabel("Von vorn anfangen")
                    }
                }
        }
    }

    /// Not a ContentUnavailableView: that one takes all the room, and below it there is something to open.
    private func sorry(_ p: LoginBrowser.Problem) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: p == .cutOff ? "person.badge.key" : "wifi.exclamationmark").font(.largeTitle).foregroundStyle(Palette.muted).accessibilityHidden(true)
                switch p {
                case .offline(let why):
                    Text("Das hat nicht geklappt").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(why).font(.subheadline).foregroundStyle(Palette.muted)
                    Button("Noch einmal") { page.open() }.buttonStyle(.borderedProminent).padding(.top, 6)
                case .cutOff:
                    Text("Die Anmeldung wurde unterbrochen").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("An deinem Passwort lag es nicht. Starte die Anmeldung neu, und wenn deine Uni einen Code verlangt, nimm einen neuen.").font(.subheadline).foregroundStyle(Palette.muted)
                    Button("Von vorn anfangen") { page.restart() }.buttonStyle(.borderedProminent).padding(.top, 6)
                    Button("Seite trotzdem zeigen") { page.showAnyway() }.font(.subheadline)
                    DisclosureGroup("Ablauf für die Fehlersuche") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(page.trace.text).font(.caption.monospaced()).textSelection(.enabled)
                            Text("Nur Seiten und Uhrzeiten, keine Eingaben.").font(.caption).foregroundStyle(Palette.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).padding(.top, 8)
                    }
                    .font(.footnote).padding(.top, 20)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
            .padding(.horizontal, 24).padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
    }

    private struct WebPage: UIViewRepresentable {
        let browser: LoginBrowser
        func makeUIView(context: Context) -> WKWebView { browser.view }
        func updateUIView(_ v: WKWebView, context: Context) {}
    }
}

/// A login runs over several pages and two servers, and each step counts once. Both servers know the student only by cookies that live
/// in the memory of WebKit's network process. iOS may end that process as soon as the app is in the background, and that is where a
/// student goes for the code of the second factor. Then the login server answers "Ungültige Anfrage" to a correct password. So the
/// browser remembers these cookies for as long as the window is open, and puts them back when the process has died.
@MainActor
@Observable
final class LoginBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum Problem: Equatable { case offline(String), cutOff }

    @ObservationIgnored let view: WKWebView
    @ObservationIgnored var onLogin: ((MoodleLogin) -> Void)?
    @ObservationIgnored private let root: String
    @ObservationIgnored private var watching: NSKeyValueObservation?
    @ObservationIgnored private var kept: [HTTPCookie] = []
    /// Counts the beginnings. What still runs from an earlier one must not bring its cookies into the new one.
    @ObservationIgnored private var round = 0
    /// A page with something to fill in, and not one of Moodle's.
    @ObservationIgnored private var isLoginForm = false
    /// The page that is on the screen.
    @ObservationIgnored private var shown: URL?
    /// Where something was sent that has not been answered yet.
    private var sending: URL?
    @ObservationIgnored private var sentAt = Date.distantPast
    private(set) var host = ""
    private(set) var isSecure = true
    private(set) var progress = 0.0
    private(set) var problem: Problem?
    private(set) var trace = LoginTrace()

    var isSending: Bool { sending != nil }

    init(root: String) {
        let c = WKWebViewConfiguration()
        // Says honestly which app is asking.
        c.applicationNameForUserAgent = "Faecher"
        view = WKWebView(frame: .zero, configuration: c)
        self.root = root
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        // No swiping back: a login step that was used once ends in an error page.
        view.allowsBackForwardNavigationGestures = false
        watching = view.observe(\.estimatedProgress) { [weak self] v, _ in
            MainActor.assumeIsolated { self?.progress = v.isLoading ? v.estimatedProgress : 1 }
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willLeave), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(hasLeft), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(isBack), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    /// "/my/" leads to the login, and back there when it is done.
    func open() {
        problem = nil
        let (round, isNew) = (round, kept.isEmpty)
        // At the beginning there is nothing to put back, and nothing to wait for.
        if isNew { Task { await putBack() } }
        Task {
            if !isNew { await putBackInTime() }
            if round == self.round, let u = URL(string: root + "/my/") { view.load(URLRequest(url: u)) }
        }
    }

    /// Everything the pages have left here goes, otherwise the same dead end could come again.
    func restart() {
        trace.note("von vorn")
        forget()
        let round = round
        Task {
            await view.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            if round == self.round { open() }
        }
    }

    /// The window is gone: nothing of this login may live on in here, or it would come back into the next one.
    func close() {
        NotificationCenter.default.removeObserver(self)
        onLogin = nil
        forget()
        if let guardian { Task { [cookieStore] in await cookieStore.deleteCookie(guardian) } }
    }

    func showAnyway() { problem = nil }

    private func forget() {
        round += 1
        view.stopLoading()
        (problem, sending, kept, shown, isLoginForm) = (nil, nil, [], nil, false)
    }

    // MARK: Cookies that outlive the network process

    private var cookieStore: WKHTTPCookieStore { view.configuration.websiteDataStore.httpCookieStore }
    private static func key(_ c: HTTPCookie) -> String { [c.name, c.domain, c.path].joined(separator: "|") }

    /// A cookie of our own for a server that does not exist. It lives exactly as long as the process: where it is missing, all others were
    /// lost too, and where it is there, a missing one was taken away by its server and stays away.
    @ObservationIgnored private let guardian = HTTPCookie(properties: [.name: "faecher", .value: "1", .domain: "waechter.invalid", .path: "/"])
    private func isAlive(_ cookies: [HTTPCookie]) -> Bool { cookies.contains { $0.domain.hasSuffix("waechter.invalid") } }

    /// What the pages have left so far.
    private func keep() async {
        let round = round
        let now = await cookieStore.allCookies()
        guard round == self.round else { return }
        guard isAlive(now) else { return await putBack() }
        kept = now
    }

    private func putBack() async {
        let round = round
        let now = await cookieStore.allCookies()
        guard round == self.round, !isAlive(now), let guardian else { return }
        let there = Set(now.map(Self.key))
        // Also over one that is there: a page that asks its server again and again may have got a new, empty session meanwhile.
        // Those with a date are on the disk and have survived.
        let lost = kept.filter { !isAlive([$0]) && ($0.isSessionOnly || !there.contains(Self.key($0))) && ($0.expiresDate ?? .distantFuture) > .now }
        for c in lost {
            await cookieStore.setCookie(c)
            guard round == self.round else { return }
        }
        await cookieStore.setCookie(guardian)
        if !lost.isEmpty { trace.note("\(lost.count) Cookies waren weg, zurückgelegt") }
    }

    /// Whatever WebKit does: nobody's login waits longer than this.
    private func putBackInTime() async {
        let (ends, end) = AsyncStream<Bool>.makeStream()
        Task { await putBack(); end.yield(true) }
        Task { try? await Task.sleep(for: .seconds(4)); end.yield(false) }
        for await inTime in ends {
            if !inTime { trace.note("Cookies: keine Antwort") }
            break
        }
    }

    @objc private func willLeave() { Task { await keep() } }
    @objc private func hasLeft() { trace.note("App verlassen") }
    @objc private func isBack() { trace.note("zurück in der App"); Task { await putBack() } }

    // MARK: The pages

    private func showAddress() {
        host = view.url?.host ?? ""
        isSecure = view.url?.scheme == "https"
    }

    func webView(_ v: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard ["https", "http", "about"].contains(action.request.url?.scheme?.lowercased() ?? "") else { return .cancel }
        guard action.targetFrame?.isMainFrame == true else { return .allow }
        let sends = action.request.httpMethod?.uppercased() == "POST"
        // A second tap, or the return key and a tap. The server would take the second one for a used step. Later it can be a server that
        // sends the same once more to itself.
        if sends, sending != nil, sending == action.request.url, sentAt.timeIntervalSinceNow > -1.5 { trace.note("doppelt, nicht gesendet"); return .cancel }
        trace.note(LoginTrace.place(action.request.url, method: action.request.httpMethod))
        if sends {
            let now = Date.now
            (sending, sentAt) = (action.request.url, now)
            // Otherwise the return key would still send.
            v.endEditing(true)
            await putBackInTime()
            letGoIfNothingHappens(now)
        }
        return .allow
    }

    /// Should WebKit drop what was sent, the page must not stay covered.
    private func letGoIfNothingHappens(_ sent: Date) {
        Task {
            try? await Task.sleep(for: .seconds(3))
            if sent == sentAt, sending != nil, !view.isLoading { sending = nil; trace.note("nichts gesendet") }
        }
    }

    func webView(_ v: WKWebView, decidePolicyFor answer: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if answer.isForMainFrame, let h = answer.response as? HTTPURLResponse { trace.note("\(h.statusCode) \(LoginTrace.place(h.url))") }
        return answer.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ v: WKWebView, didCommit navigation: WKNavigation!) {
        (sending, isLoginForm) = (nil, false)
        shown = v.url
        showAddress()
    }

    func webView(_ v: WKWebView, didFinish navigation: WKNavigation!) {
        showAddress()
        progress = 1
        Task {
            await keep()
            await look()
            await lookForDeadEnd()
        }
    }

    func webView(_ v: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ v: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        // A second submission that was held back also ends here, while the first is under way or about to be.
        if !view.isLoading, sentAt.timeIntervalSinceNow < -5 || sending == nil { (progress, sending) = (1, nil) }
        // Replaced by the next page, or a file instead of a page: nothing went wrong.
        let e = error as NSError
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        sending = nil
        trace.note("Fehler \(e.code)")
        problem = .offline(e.code == NSURLErrorCannotFindHost ? "Diese Adresse gibt es nicht. Hast du dich vertippt?" : "Die Seite ließ sich nicht laden. Bist du online, und stimmt die Adresse?")
    }

    /// iOS has ended the page itself: the same step once more, which still is unused.
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) {
        trace.note("Seite beendet, neu geladen")
        sending = nil
        Task {
            await putBack()
            if let shown { v.load(URLRequest(url: shown)) } else { open() }
        }
    }

    /// A link that wants a new window: beside a login form it is help or an imprint, and must not replace what is filled in. Elsewhere it can be the way to the login.
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard action.targetFrame == nil, let url = action.request.url else { return nil }
        if isLoginForm, action.navigationType == .linkActivated, ["https", "http"].contains(url.scheme?.lowercased() ?? "") { UIApplication.shared.open(url) } else { v.load(action.request) }
        return nil
    }

    /// Looks at the headings and at whether there is something to fill in, not at what is filled in.
    private func lookForDeadEnd() async {
        let script = """
        (function () {
          var seen = function (e) { return e.getClientRects().length > 0 }, t = [document.title];
          document.querySelectorAll('h1,h2,h3,h4').forEach(function (e) { if (seen(e)) t.push(e.textContent) });
          var form = Array.from(document.querySelectorAll('input:not([type=hidden]),select')).some(seen);
          return [t.join(' ').slice(0, 2000), window.M && M.cfg ? 'moodle' : form ? 'form' : ''];
        })()
        """
        let round = round
        guard let said = try? await view.evaluateJavaScript(script) as? [String], said.count == 2, round == self.round else { return }
        isLoginForm = said[1] == "form"
        guard said[1].isEmpty, LoginTrace.isDeadEnd(said[0]) else { return }
        trace.note("unterbrochen")
        problem = .cutOff
    }

    /// Is somebody logged in on this page? Asks only for what Moodle itself writes into its pages, nothing that was typed.
    private func look() async {
        let script = "(function () { var c = window.M && M.cfg; return c && c.sesskey ? [String(c.wwwroot || ''), c.userId === undefined ? '' : String(c.userId), document.body.className, navigator.userAgent] : null })()"
        guard let url = view.url, let said = try? await view.evaluateJavaScript(script) as? [String], said.count == 4,
              !["0", "1"].contains(said[1]), !said[2].split(separator: " ").contains("notloggedin"), !url.path.contains("/login/"), !url.path.contains("policy"),
              let root = MoodleClient.root(from: said[0].isEmpty ? url.absoluteString : said[0]), let host = URL(string: root)?.host, host == url.host?.lowercased() else { return }
        let cookies = await view.configuration.websiteDataStore.httpCookieStore.allCookies().filter { c in
            let d = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == d || host.hasSuffix("." + d)
        }
        guard !cookies.isEmpty, let onLogin else { return }
        self.onLogin = nil
        onLogin(MoodleLogin(root: root, cookies: cookies.map(MoodleLogin.Cookie.init), agent: said[3]))
    }
}
