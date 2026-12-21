import SwiftUI
import WebKit

/// The note editor: the same one as on the website, in a web view with its page built in (NoteEditorPage), so it works
/// offline and formats text the same everywhere. It can't load or open anything itself; links open in the browser.
struct NoteEditorView {
    let note: Note
    /// Changes when the text should get the cursor (Return in the title).
    var focus = 0
    let onChange: (UUID, [RichBlock], String?) -> Void
    @Environment(\.openURL) private var openURL
    @AppStorage(AppFont.key) private var font = AppFont.defaultFamily

    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var view: NoteEditorView?
        private(set) var web: WKWebView!
        private var ready = false
        private var shown: Note?
        private var shownFont = ""
        private var focused = 0
        #if DEBUG
        /// Test runs: the editor on screen.
        static weak var current: Coordinator?
        #endif

        func make() -> WKWebView {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.userContentController.add(Weak(self), name: "note")
            web = WKWebView(frame: .zero, configuration: config)
            web.navigationDelegate = self
            #if DEBUG
            Self.current = self
            #if os(macOS)
            // Test windows sit behind others, where web views don't paint; this makes them paint for the screenshot.
            let paint = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
            if LaunchOptions.has("-noActivate"), web.responds(to: paint) { web.setValue(false, forKey: "windowOcclusionDetectionEnabled") }
            #endif
            #endif
            #if os(macOS)
            web.setValue(false, forKey: "drawsBackground")
            #else
            web.isOpaque = false; web.backgroundColor = .clear; web.scrollView.backgroundColor = .clear
            web.scrollView.isScrollEnabled = false   // the text scrolls inside the page, under the toolbar
            #endif
            load()
            return web
        }
        private func load() { ready = false; shown = nil; web.loadHTMLString(NoteEditorPage.html, baseURL: nil) }

        /// Gives the page the note, unless it already has this version.
        func update(_ v: NoteEditorView) {
            view = v
            guard ready else { return }
            let n = v.note, first = shown?.id != n.id
            if first || shown?.rich != n.rich || shown?.body != n.body || shown?.docRev != n.docRev || shownFont != v.font {
                shown = n; shownFont = v.font
                var a: [String: Any] = ["id": n.id.uuidString, "body": n.body, "docRev": n.docRev ?? "", "focus": false]
                if let rich = n.rich, let d = try? JSONEncoder().encode(rich), let j = try? JSONSerialization.jsonObject(with: d) { a["rich"] = j }
                if v.font != AppFont.system { a["font"] = v.font }
                #if os(macOS)
                a["size"] = 14.5 * Double(AppFont.scale)
                #else
                a["size"] = Double(UIFontMetrics(forTextStyle: .body).scaledValue(for: 17 * AppFont.scale))
                #endif
                web.callAsyncJavaScript("cadence.show(note)", arguments: ["note": a], in: nil, in: .page) { _ in }
            }
            if focused != v.focus {
                focused = v.focus
                #if os(macOS)
                web.window?.makeFirstResponder(web)
                #endif
                web.evaluateJavaScript("cadence.focus(); 0") { _, _ in }
            }
        }

        /// Typing is saved a moment after it stops; leaving the note saves it at once. (The web view lives until that's done.)
        func finish() {
            let web = web!, me = self
            web.evaluateJavaScript("cadence.flush()") { _, _ in withExtendedLifetime((web, me)) { web.configuration.userContentController.removeScriptMessageHandler(forName: "note") } }
        }

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let m = message.body as? [String: Any], let v = view else { return }
            switch m["type"] as? String {
            case "ready":
                ready = true
                update(v)
            case "change":
                guard let id = (m["id"] as? String).flatMap(UUID.init(uuidString:)), let s = m["blocks"] as? String,
                      let blocks = try? JSONDecoder().decode([RichBlock].self, from: Data(s.utf8)) else { return }
                let rev = (m["docRev"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                // The page has this version already.
                if var n = shown, n.id == id { n.rich = blocks; n.body = blocks.plainText; n.docRev = rev; shown = n }
                v.onChange(id, blocks, rev)
            case "open":
                if let u = (m["url"] as? String).flatMap(URL.init(string:)), ["http", "https", "mailto"].contains(u.scheme?.lowercased()) { v.openURL(u) }
            default: break
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Only its own page. ("Reload" in the web view's menu starts it again with the note.)
            if action.navigationType == .reload { load(); return .cancel }
            return action.navigationType == .other ? .allow : .cancel
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }
    }

    /// WebKit keeps message handlers alive; this lets the coordinator go when the view does.
    private final class Weak: NSObject, WKScriptMessageHandler {
        weak var to: Coordinator?
        init(_ c: Coordinator) { to = c }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { to?.userContentController(c, didReceive: message) }
    }
}

#if os(macOS)
extension NoteEditorView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { context.coordinator.view = self; return context.coordinator.make() }
    func updateNSView(_ web: WKWebView, context: Context) { context.coordinator.update(self) }
    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) { coordinator.finish() }
}
#else
extension NoteEditorView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { context.coordinator.view = self; return context.coordinator.make() }
    func updateUIView(_ web: WKWebView, context: Context) { context.coordinator.update(self) }
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) { coordinator.finish() }
}
#endif
