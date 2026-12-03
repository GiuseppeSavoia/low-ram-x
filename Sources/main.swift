// MiniX: x.com in una finestra leggera. Una sola pagina, niente autoplay, tracker bloccati,
// pagina scaricata dopo 5 minuti con la finestra nascosta, modalità leggera senza video (⌘⇧L).
import AppKit
import WebKit

let HOME = URL(string: "https://x.com/home")!
let INTERNAL = ["x.com", "twitter.com", "twimg.com", "t.co"]
let LOGIN = ["accounts.google.com", "appleid.apple.com"]
let UNLOAD_AFTER: TimeInterval = 300
let SAFARI_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

// Domini e percorsi di tracciamento/pubblicità bloccati con il content blocker nativo di WebKit.
let RULES = """
[
 {"trigger":{"url-filter":"^https?://([^/]+\\\\.)?(ads-twitter\\\\.com|ads-api\\\\.(x|twitter)\\\\.com|analytics\\\\.(x|twitter)\\\\.com)"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"^https?://([^/]+\\\\.)?(google-analytics\\\\.com|googletagmanager\\\\.com|doubleclick\\\\.net|googlesyndication\\\\.com)"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"/1\\\\.1/jot/"},"action":{"type":"block"}}
]
"""

// Modalità leggera: blocca video e GIF (su X sono mp4), la parte più pesante della timeline.
let LIGHT_RULES = """
[
 {"trigger":{"url-filter":"^https?://video\\\\.twimg\\\\.com/"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"(amplify_video|ext_tw_video|tweet_video)"},"action":{"type":"block"}},
 {"trigger":{"url-filter":".*","resource-type":["media"]},"action":{"type":"block"}}
]
"""

func host(_ u: URL?) -> String { u?.host?.lowercased() ?? "" }
func matches(_ h: String, _ list: [String]) -> Bool { list.contains { h == $0 || h.hasSuffix("." + $0) } }

final class App: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    var window: NSWindow!
    var web: WKWebView?
    var rules: WKContentRuleList?
    var lightRules: WKContentRuleList?
    var light: Bool {   // attiva di default
        get { UserDefaults.standard.object(forKey: "light") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "light") }
    }
    var lastURL = HOME
    var unloadTimer: Timer?
    var popup: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 900),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "MiniX"
        window.setFrameAutosaveName("MiniXWindow")
        window.isReleasedWhenClosed = false
        window.delegate = self
        if window.frame.origin == .zero { window.center() }
        window.makeKeyAndOrderFront(nil)
        let store = WKContentRuleListStore.default()!
        store.compileContentRuleList(forIdentifier: "minix", encodedContentRuleList: RULES) { [weak self] list, err in
            if let err { NSLog("MiniX regole: \(err)") }
            self?.rules = list
            store.compileContentRuleList(forIdentifier: "minix-light", encodedContentRuleList: LIGHT_RULES) { list, err in
                if let err { NSLog("MiniX regole leggere: \(err)") }
                self?.lightRules = list
                self?.load()
            }
        }
        let nc = NotificationCenter.default
        // Scarica solo quando la finestra non si vede (coperta, ridotta, chiusa); ricarica quando torna visibile.
        nc.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        nc.addObserver(self, selector: #selector(visibilityChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: pagina

    func makeWebView() -> WKWebView {
        let c = WKWebViewConfiguration()
        c.mediaTypesRequiringUserActionForPlayback = .all   // niente autoplay
        c.websiteDataStore = .default()                     // login salvato
        if let rules { c.userContentController.add(rules) }
        if light, let lightRules { c.userContentController.add(lightRules) }
        let w = WKWebView(frame: .zero, configuration: c)
        w.customUserAgent = SAFARI_UA
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        return w
    }

    func load() {
        guard web == nil else { return }
        let w = makeWebView()
        window.contentView = w
        w.load(URLRequest(url: lastURL))
        web = w
    }

    // Rimuovere la WKWebView chiude il suo processo WebContent: è lì che sta quasi tutta la RAM.
    func unload() {
        guard let w = web else { return }
        if let u = w.url, matches(host(u), INTERNAL) { lastURL = u }
        w.stopLoading()
        window.contentView = NSView()
        web = nil
    }

    var onScreen: Bool { window.isVisible && window.occlusionState.contains(.visible) }

    @objc func visibilityChanged() {
        unloadTimer?.invalidate(); unloadTimer = nil
        if onScreen {
            load()
        } else {
            unloadTimer = Timer.scheduledTimer(withTimeInterval: UNLOAD_AFTER, repeats: false) { [weak self] _ in
                guard let self, !self.onScreen else { return }
                self.unload()
            }
        }
    }

    // MARK: link e popup

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = action.request.url, h = host(u)
        let mainFrame = action.targetFrame?.isMainFrame ?? true
        if webView === web, mainFrame, let u, u.scheme?.hasPrefix("http") == true,
           !matches(h, INTERNAL), !matches(h, LOGIN) {
            NSWorkspace.shared.open(u)          // link esterni nel browser predefinito
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    // Accesso con Google/Apple: finestrella popup. Altri target=_blank: stessa pagina o browser.
    func webView(_ webView: WKWebView, createWebViewWith c: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let u = action.request.url, h = host(u)
        if matches(h, LOGIN) || u == nil || u?.absoluteString == "about:blank" {
            let pw = WKWebView(frame: .zero, configuration: c)
            pw.customUserAgent = SAFARI_UA
            pw.uiDelegate = self
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
                               styleMask: [.titled, .closable], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.contentView = pw
            win.center(); win.makeKeyAndOrderFront(nil)
            popup = win
            return pw
        }
        if let u {
            if matches(h, INTERNAL) { web?.load(URLRequest(url: u)) } else { NSWorkspace.shared.open(u) }
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView.window === popup { popup?.close(); popup = nil }
    }

    // Se il processo della pagina muore (memoria), ricarica.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // MARK: finestra

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window { unload(); window.orderOut(nil); return false }
        return true
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil); load(); return true
    }

    // MARK: menu (serve anche per far funzionare ⌘C / ⌘V nella pagina)

    func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let it = NSMenuItem(); let m = NSMenu(title: title)
            items.forEach(m.addItem); it.submenu = m; main.addItem(it)
        }
        func item(_ t: String, _ a: Selector, _ k: String, _ target: AnyObject? = nil, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.target = target; i.keyEquivalentModifierMask = mods; return i
        }
        sub("MiniX", [item("Esci da MiniX", #selector(NSApplication.terminate(_:)), "q")])
        sub("Composizione", [
            item("Annulla", Selector(("undo:")), "z"),
            item("Ripeti", Selector(("redo:")), "z", nil, [.command, .shift]),
            .separator(),
            item("Taglia", #selector(NSText.cut(_:)), "x"),
            item("Copia", #selector(NSText.copy(_:)), "c"),
            item("Incolla", #selector(NSText.paste(_:)), "v"),
            item("Seleziona tutto", #selector(NSText.selectAll(_:)), "a")])
        sub("Vista", [
            item("Home", #selector(goHome), "1", self),
            item("Indietro", #selector(goBack), "[", self),
            item("Ricarica", #selector(reload), "r", self),
            item("Copia link della pagina", #selector(copyLink), "l", self),
            .separator(),
            item("Sempre in primo piano", #selector(toggleTop(_:)), "t", self),
            { let i = item("Modalità leggera (niente video)", #selector(toggleLight(_:)), "l", self, [.command, .shift])
              i.state = light ? .on : .off; return i }()])
        sub("Finestra", [
            item("Riduci", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Chiudi", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = main
    }

    @objc func goHome() { load(); web?.load(URLRequest(url: HOME)) }
    @objc func goBack() { web?.goBack() }
    @objc func reload() { load(); web?.reload() }
    @objc func copyLink() {
        guard let u = web?.url else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(u.absoluteString, forType: .string)
    }
    @objc func toggleLight(_ s: NSMenuItem) {
        light.toggle()
        s.state = light ? .on : .off
        if let w = web, let lightRules {
            if light { w.configuration.userContentController.add(lightRules) }
            else { w.configuration.userContentController.remove(lightRules) }
            w.reload()
        }
    }
    @objc func toggleTop(_ s: NSMenuItem) {
        window.level = window.level == .floating ? .normal : .floating
        s.state = window.level == .floating ? .on : .off
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
