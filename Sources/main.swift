// Typix for Mac: a small native window around https://typix.pages.dev
// Swift + AppKit + WKWebView, no third-party code.
import AppKit
import WebKit
import AuthenticationServices

let homeURL = URL(string: "https://typix.pages.dev/app.html")!
let siteURL = URL(string: "https://typix.pages.dev")!
// Real Safari user agent, so Google sign-in does not refuse the embedded view.
let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

/// Hosts that stay inside the app window (Typix itself and the sign-in / payment pages it sends people to).
func staysInApp(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased() else { return true }
    if ["about", "blob", "data", "javascript"].contains(scheme) { return true }
    guard scheme == "http" || scheme == "https", let host = url.host?.lowercased() else { return false }
    let exact: Set<String> = ["typix.pages.dev", "accounts.google.com", "appleid.apple.com",
                              "github.com", "checkout.stripe.com", "challenges.cloudflare.com"]
    if exact.contains(host) { return true }
    let suffixes = [".typix.pages.dev", ".supabase.co", ".google.com", ".apple.com", ".stripe.com"]
    return suffixes.contains { host.hasSuffix($0) }
}

final class TypixWindow: NSWindow {
    // Keys the page does not use should not make the Mac beep.
    override func noResponder(for eventSelector: Selector) {}
}

final class WebController: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, ASWebAuthenticationPresentationContextProviding {
    let webView: WKWebView
    private var lastURL: URL = homeURL

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.applicationNameForUserAgent = "Typix-Mac"
        // No WebRTC: Typix does not use it, and the Cloudflare captcha's WebRTC probe would make macOS ask
        // "Allow Typix to find devices on local networks?". Turned off in WebKit, and hidden from page scripts too.
        Self.disablePeerConnections(config.preferences)
        let noRTC = "try{for(const k of ['RTCPeerConnection','webkitRTCPeerConnection','RTCDataChannel'])Object.defineProperty(window,k,{value:undefined,configurable:true,writable:true})}catch(e){}"
        config.userContentController.addUserScript(
            WKUserScript(source: noRTC, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let flag = "window.TYPIX_MAC_APP=1;document.documentElement.setAttribute('data-macapp','1');"
        config.userContentController.addUserScript(
            WKUserScript(source: flag, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(self, name: "typixAuth")
        webView.customUserAgent = safariUA
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(macOS 13.3, *) { webView.isInspectable = true }
    }

    /// WKPreferences' `_setPeerConnectionEnabled:` (WebKit's own switch for WebRTC), only if this macOS has it.
    private static func disablePeerConnections(_ prefs: WKPreferences) {
        let sel = NSSelectorFromString("_setPeerConnectionEnabled:")
        guard prefs.responds(to: sel), let m = class_getInstanceMethod(type(of: prefs), sel) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(m), to: Setter.self)(prefs, sel, false)
    }


    // MARK: native sign-in (Google / Apple / GitHub) in a secure Apple sign-in window
    private var authSession: ASWebAuthenticationSession?
    private var pendingJS: String?
    private static let tokenRE = try! NSRegularExpression(pattern: "^[A-Za-z0-9._-]{10,4096}$")

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        webView.window ?? NSApp.windows.first ?? ASPresentationAnchor()
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "typixAuth", let body = message.body as? [String: Any],
              let provider = body["provider"] as? String else { return }
        let next = (body["next"] as? String) ?? "/app.html"
        startNativeAuth(provider: provider, next: next)
    }

    func startNativeAuth(provider: String, next: String) {
        guard ["google", "apple", "github"].contains(provider) else { return }
        let safeNext = (next.hasPrefix("/") && !next.hasPrefix("//")) ? next : "/app.html"
        guard authSession == nil else { return }
        var c = URLComponents(string: "https://typix.pages.dev/login.html")!
        c.queryItems = [URLQueryItem(name: "native", value: provider), URLQueryItem(name: "next", value: safeNext)]
        guard let url = c.url else { return }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "typix") { [weak self] cb, err in
            guard let self else { return }
            self.authSession = nil
            if let err {
                let cancelled = (err as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                self.callPage("window.__typixNativeAuthError && window.__typixNativeAuthError(\(Self.js(cancelled ? "cancelled" : "sign-in failed")))", wait: false)
                return
            }
            self.handleCallback(cb)
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        if !session.start() { authSession = nil; callPage("window.__typixNativeAuthError && window.__typixNativeAuthError(\(Self.js("could not start")))", wait: false) }
    }

    private func handleCallback(_ url: URL?) {
        guard let url, url.scheme == "typix", url.host == "auth", let frag = url.fragment else {
            return callPage("window.__typixNativeAuthError && window.__typixNativeAuthError(\(Self.js("bad callback")))", wait: false)
        }
        var f: [String: String] = [:]
        for part in frag.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if kv.count == 2 { f[String(kv[0])] = String(kv[1]).removingPercentEncoding ?? "" }
        }
        if let e = f["error"] {
            return callPage("window.__typixNativeAuthError && window.__typixNativeAuthError(\(Self.js(String(e.prefix(200)))))", wait: false)
        }
        func ok(_ t: String?) -> Bool { guard let t else { return false }
            return Self.tokenRE.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil }
        guard ok(f["at"]), ok(f["rt"]) else {
            return callPage("window.__typixNativeAuthError && window.__typixNativeAuthError(\(Self.js("bad tokens")))", wait: false)
        }
        let n = f["next"] ?? "/app.html"
        let next = (n.hasPrefix("/") && !n.hasPrefix("//")) ? n : "/app.html"
        callPage("window.__typixNativeAuth && window.__typixNativeAuth(\(Self.js(f["at"]!)), \(Self.js(f["rt"]!)), \(Self.js(next)))", wait: true)
    }

    /// JSON-encoded string literal, safe to put inside JavaScript.
    private static func js(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), var t = String(data: d, encoding: .utf8) else { return "\"\"" }
        t.removeFirst(); t.removeLast(); return t
    }

    /// Runs script in the page. If the page is not on typix.pages.dev, loads the login page first and runs it after load.
    private func callPage(_ script: String, wait: Bool) {
        if webView.url?.host == siteURL.host { webView.evaluateJavaScript(script, completionHandler: nil); return }
        pendingJS = script
        webView.load(URLRequest(url: URL(string: "https://typix.pages.dev/login.html")!))
    }

    func loadHome() { webView.load(URLRequest(url: homeURL)) }

    // MARK: navigation policy
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "typix-retry" { retry(); return decisionHandler(.cancel) }
        let isMain = action.targetFrame?.isMainFrame ?? false
        // Old flow: Google blocks sign-in inside an embedded view. Use the secure Apple sign-in window instead.
        if isMain, scheme == "https", url.host?.lowercased() == "accounts.google.com" {
            startNativeAuth(provider: "google", next: "/app.html"); return decisionHandler(.cancel)
        }
        // mailto:, tel:, app links: hand to macOS.
        if isMain, !["http", "https", "about", "blob", "data", "javascript"].contains(scheme) {
            NSWorkspace.shared.open(url); return decisionHandler(.cancel)
        }
        // Frames inside the page (captcha, embeds) and redirects always stay; only clicked links leave.
        if !isMain || action.navigationType != .linkActivated || staysInApp(url) { return decisionHandler(.allow) }
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }

    // target=_blank and window.open
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.scheme == "http" || url.scheme == "https" {
            if staysInApp(url) { webView.load(action.request) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let u = webView.url, u.scheme == "https" { lastURL = u }
        if let js = pendingJS, webView.url?.host == siteURL.host { pendingJS = nil; webView.evaluateJavaScript(js, completionHandler: nil) }
        if let path = UserDefaults.standard.string(forKey: "TypixSnapshot") { scheduleSnapshot(path) }
    }

    /// Test hook, only when started with `-TypixSnapshot /path/out.png`: a few seconds after a page
    /// loads, saves a picture of the page plus a small JSON report next to it. Lets tests check the app
    /// without bringing its window to the front (macOS does not paint covered windows).
    private var snapshotWork: DispatchWorkItem?
    private func scheduleSnapshot(_ path: String) {
        snapshotWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let js = """
            JSON.stringify({url: location.href, title: document.title, macapp: document.documentElement.getAttribute('data-macapp'),
              flag: window.TYPIX_MAC_APP || 0, nativeAuth: !!(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.typixAuth), ua: navigator.userAgent, rtc: typeof window.RTCPeerConnection,
              captchaToken: ((document.querySelector('[name="cf-turnstile-response"]') || {}).value || '').length,
              downloadForMacVisible: [...document.querySelectorAll('a,button')].some(e => /download for mac/i.test(e.textContent || '') && e.offsetParent !== null)})
            """
            self.webView.evaluateJavaScript(js) { result, _ in
                try? ((result as? String) ?? "{}").write(toFile: path + ".json", atomically: true, encoding: .utf8)
            }
            self.webView.takeSnapshot(with: nil) { image, _ in
                guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else { return }
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }
        snapshotWork = work
        let delay = max(UserDefaults.standard.double(forKey: "TypixSnapshotDelay"), 5)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204) { return }  // policy stop, plug-in handled
        if let failing = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL, failing.scheme == "https" { lastURL = failing }
        webView.loadHTMLString(offlinePage, baseURL: nil)
    }

    func retry() { webView.load(URLRequest(url: lastURL)) }

    // JS alert / confirm / file pickers
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = "Typix"; a.informativeText = message
        if let w = webView.window { a.beginSheetModal(for: w) { _ in completionHandler() } } else { a.runModal(); completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = "Typix"; a.informativeText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        if let w = webView.window { a.beginSheetModal(for: w) { completionHandler($0 == .alertFirstButtonReturn) } }
        else { completionHandler(a.runModal() == .alertFirstButtonReturn) }
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel(); p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.begin { completionHandler($0 == .OK ? p.urls : nil) }
    }
}

let offlinePage = """
<!doctype html><html><head><meta charset="utf-8"><title>Typix</title><style>
:root{color-scheme:light dark}body{margin:0;height:100vh;display:grid;place-items:center;
font:16px -apple-system,system-ui,sans-serif;background:#f1f0ee;color:#1a1a1a}
@media(prefers-color-scheme:dark){body{background:#141414;color:#eee}}
.box{text-align:center;max-width:420px;padding:24px}h1{font-size:24px;margin:0 0 8px}
p{opacity:.75;margin:0 0 22px;line-height:1.45}
button{font:600 16px -apple-system,system-ui,sans-serif;padding:12px 26px;border-radius:12px;border:0;
background:#f07a0e;color:#fff;cursor:pointer;box-shadow:0 3px 0 #a34f00}
button:active{transform:translateY(2px);box-shadow:0 1px 0 #a34f00}</style></head>
<body><div class="box"><h1>Can't reach Typix</h1>
<p>Check your internet connection, then try again.</p>
<button onclick="location.href='typix-retry://now'">Try again</button></div></body></html>
"""

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow?
    let web = WebController()

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        makeWindow()
        web.loadHome()
    }

    func makeWindow() {
        let w = TypixWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable],
                            backing: .buffered, defer: false)
        w.title = "Typix"
        w.minSize = NSSize(width: 900, height: 640)
        w.isReleasedWhenClosed = false
        w.contentView = web.webView
        w.delegate = self
        let key = "NSWindow Frame TypixMainWindow2"
        let hadSaved = UserDefaults.standard.string(forKey: key) != nil
        w.setFrameAutosaveName("TypixMainWindow2")
        // First ever open: fill the whole visible screen. Later opens keep the saved size.
        if !hadSaved, let vf = NSScreen.main?.visibleFrame { w.setFrame(vf, display: false) }
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(web.webView)
        window = w
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { window?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: menus
    func buildMenu() {
        let main = NSMenu()
        func item(_ title: String, _ action: Selector?, _ key: String, _ mods: NSEvent.ModifierFlags = .command,
                  target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = target; return i
        }
        func top(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title); items.forEach { m.addItem($0) }
            let holder = NSMenuItem(); holder.submenu = m; main.addItem(holder); return m
        }
        _ = top("Typix", [
            item("About Typix", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("Hide Typix", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
            .separator(),
            item("Quit Typix", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = top("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        _ = top("View", [
            item("Reload", #selector(reload), "r", target: self),
            item("Back", #selector(goBack), "[", target: self),
            item("Forward", #selector(goForward), "]", target: self),
            .separator(),
            item("Actual Size", #selector(zoomReset), "0", target: self),
            item("Zoom In", #selector(zoomIn), "=", target: self),
            item("Zoom Out", #selector(zoomOut), "-", target: self),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        let win = top("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:)), ""),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            .separator(),
            item("Typix", #selector(showMain), "1", target: self),
        ])
        NSApp.windowsMenu = win
        let help = top("Help", [item("Typix Website", #selector(openSite), "?", target: self)])
        NSApp.helpMenu = help
        NSApp.mainMenu = main
    }

    @objc func reload() {
        if web.webView.url?.scheme == "https" { web.webView.reload() } else { web.retry() }
    }
    @objc func goBack() { web.webView.goBack() }
    @objc func goForward() { web.webView.goForward() }
    @objc func zoomIn() { web.webView.pageZoom = min(web.webView.pageZoom + 0.1, 3) }
    @objc func zoomOut() { web.webView.pageZoom = max(web.webView.pageZoom - 0.1, 0.5) }
    @objc func zoomReset() { web.webView.pageZoom = 1 }
    @objc func showMain() { window?.makeKeyAndOrderFront(nil) }
    @objc func openSite() { NSWorkspace.shared.open(siteURL) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
