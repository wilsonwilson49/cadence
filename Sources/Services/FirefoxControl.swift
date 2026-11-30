import AppKit
import ApplicationServices

/// Firefox (and the browsers built on it) can't be scripted the way Safari and Chrome can: its AppleScript only
/// knows windows, not tabs or addresses. So Cadence reads the page's address through macOS Accessibility, the same
/// way screen readers do, and blocks a site by putting the "blocked" page's address in the address bar and pressing
/// Return, so the page changes in its own tab (like the other browsers), in the right window and profile.
/// That needs Cadence turned on in System Settings › Privacy & Security › Accessibility.
///
/// Firefox builds its accessibility tree only once something asks for it (AXEnhancedUserInterface, what VoiceOver
/// sets). Until then its windows look empty: no toolbar, no address bar, no page.
@MainActor
enum FirefoxControl {
    /// Firefox and its relatives (they share Firefox's address bar, so the same reading works).
    static let bundleIDs: Set<String> = [
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "app.zen-browser.zen", "io.gitlab.librewolf-community", "net.waterfox.waterfox", "one.ablaze.floorp",
    ]

    static func handles(_ bundleID: String?) -> Bool { bundleID.map(bundleIDs.contains) ?? false }

    /// Whether any of them is installed (Settings only mentions Firefox if so).
    static var installed: Bool {
        bundleIDs.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    static var allowed: Bool { AXIsProcessTrusted() }

    /// Shows macOS's "Cadence would like to control this computer using accessibility features" prompt,
    /// which leads to the switch in System Settings.
    static func askForAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Reading the address bar

    /// The address bar and the page area found for each window, so a window is only searched once.
    private static var cache: [(window: AXUIElement, bar: AXUIElement, panels: AXUIElement?)] = []
    /// When each Firefox was last asked for its accessibility tree. Those Cadence turned on are turned off again
    /// when blocking ends (it costs Firefox some speed).
    private static var wokenAt: [pid_t: Date] = [:]

    /// Asks Firefox for its accessibility tree. (It answers with an error and does it anyway.)
    private static func wake(_ pid: pid_t) {
        if let t = wokenAt[pid], Date().timeIntervalSince(t) < 6 { return }
        let app = AXUIElementCreateApplication(pid)
        if wokenAt[pid] == nil, (value(app, "AXEnhancedUserInterface") as? Bool) == true { return }   // VoiceOver's doing
        wokenAt[pid] = Date()
        _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    /// Blocking is over: Firefox can stop keeping its accessibility tree up to date.
    static func release() {
        guard !wokenAt.isEmpty else { return }
        if !NSWorkspace.shared.isVoiceOverEnabled {
            for pid in wokenAt.keys where NSRunningApplication(processIdentifier: pid) != nil {
                _ = AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
            }
        }
        wokenAt = [:]; cache = []
    }

    /// The site open in the front window, or nil if it can't be told (yet: the first look only wakes Firefox up).
    static func currentHost(pid: pid_t) -> String? {
        guard allowed else { return nil }
        // Accessibility calls wait on Firefox; never let a busy Firefox hold Cadence up for long.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        guard let (bar, panels) = parts(pid: pid) else { wake(pid); return nil }
        // The page itself says where it is, even in full screen (no toolbar) or while you're typing an address.
        if let page = panels.flatMap(webArea), let url = value(page, kAXURLAttribute) {
            let text = (url as? URL)?.absoluteString ?? (url as? String) ?? ""
            if let h = host(ofAddress: text) { return h }
        }
        // While the address bar has the cursor, its text is whatever you're typing, not the page you're on.
        if (value(bar, kAXFocusedAttribute) as? Bool) == true { return nil }
        guard let text = value(bar, kAXValueAttribute) as? String else { return nil }
        return host(ofAddress: text)
    }

    /// The front window's address bar and page area.
    private static func parts(pid: pid_t) -> (bar: AXUIElement, panels: AXUIElement?)? {
        let app = AXUIElementCreateApplication(pid)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
                ?? (value(app, kAXWindowsAttribute) as? [AXUIElement])?.first else { return nil }
        // Closed windows, and ones Firefox has rebuilt since: searched afresh.
        cache.removeAll { value($0.window, kAXRoleAttribute) == nil || value($0.bar, kAXRoleAttribute) == nil }
        if let hit = cache.first(where: { CFEqual($0.window, window) }) { return (hit.bar, hit.panels) }
        guard let bar = search(window) else { return nil }
        let panels = find(window, id: "tabbrowser-tabpanels", depth: 4)
        cache.append((window, bar, panels))
        return (bar, panels)
    }

    /// The open tab's page, inside the page area (tabs in the background aren't in it).
    private static func webArea(_ panels: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(panels, 0)]
        var i = 0
        while i < queue.count, i < 80 {
            let (e, depth) = queue[i]; i += 1
            if (value(e, kAXRoleAttribute) as? String) == "AXWebArea" { return e }
            if depth < 8, let kids = value(e, kAXChildrenAttribute) as? [AXUIElement] { queue += kids.map { ($0, depth + 1) } }
        }
        return nil
    }

    private static func find(_ root: AXUIElement, id: String, depth: Int) -> AXUIElement? {
        if (value(root, "AXDOMIdentifier") as? String) == id { return root }
        guard depth > 0 else { return nil }
        for k in (value(root, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            if let hit = find(k, id: id, depth: depth - 1) { return hit }
        }
        return nil
    }

    /// Breadth first through the window's toolbars. The address bar is the text field Firefox calls "urlbar-input"
    /// (or, failing that, the one whose label mentions an address). Web pages are skipped: they're big and never it.
    private static func search(_ window: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var i = 0
        var fallback: AXUIElement?
        while i < queue.count, i < 2500 {
            let (e, depth) = queue[i]; i += 1
            let role = value(e, kAXRoleAttribute) as? String ?? ""
            if role == "AXWebArea", depth > 1 { continue }
            if role == kAXTextFieldRole || role == kAXComboBoxRole {
                if (value(e, "AXDOMIdentifier") as? String) == "urlbar-input" { return e }
                let label = [kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXTitleAttribute]
                    .compactMap { value(e, $0) as? String }.joined(separator: " ").lowercased()
                if fallback == nil, label.contains("address") { fallback = e }
            }
            if depth < 40, let kids = value(e, kAXChildrenAttribute) as? [AXUIElement] {
                queue += kids.map { ($0, depth + 1) }
            }
        }
        return fallback
    }

    /// "youtube.com/watch?v=…" (Firefox hides https://), "https://www.reddit.com/r/…" → the host, lowercased.
    /// Searches, about: pages and the like give nil.
    nonisolated static func host(ofAddress text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let r = s.range(of: "://") {
            s = String(s[r.upperBound...])
        } else if s.contains(":") && !s.contains(".") {
            return nil   // about:blank, about:newtab
        }
        guard let first = s.split(whereSeparator: { "/?#".contains($0) }).first else { return nil }
        var h = String(first)
        if h.contains(" ") { return nil }   // a search, not an address
        if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
        if let colon = h.firstIndex(of: ":") { h = String(h[..<colon]) }
        h = h.lowercased()
        return h.contains(".") ? h : nil
    }

    // MARK: Blocking

    /// Sends the open tab to the blocked page: its address goes in the address bar, then Return. Return is only sent
    /// once the address bar has the cursor and holds that address, so it can never land in the page instead. If that
    /// doesn't work out, the tab is closed (⌘W) and the page opened in a new one (⌘⇧T brings the tab back).
    static func sendFrontTab(pid: pid_t, appURL: URL?, to page: URL, then done: ((Bool) -> Void)? = nil) {
        guard let bar = parts(pid: pid)?.bar else { replaceFrontTab(pid: pid, appURL: appURL, with: page); done?(false); return }
        press(53, pid: pid)   // Esc: out of full screen, menus and whatever was being typed in the address bar
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            _ = AXUIElementSetAttributeValue(bar, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                _ = AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, page.absoluteString as CFString)
                submit(bar, pid: pid, page: page, tries: 12) { ok in
                    if !ok { replaceFrontTab(pid: pid, appURL: appURL, with: page) }
                    done?(ok)
                }
            }
        }
    }

    /// Waits (up to 1.2 s) for the address bar to hold the page's address and have the cursor, then presses Return.
    private static func submit(_ bar: AXUIElement, pid: pid_t, page: URL, tries: Int, done: @escaping (Bool) -> Void) {
        let text = (value(bar, kAXValueAttribute) as? String) ?? ""
        let app = AXUIElementCreateApplication(pid)
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        let hasCursor = (value(bar, kAXFocusedAttribute) as? Bool) == true
            || element(app, kAXFocusedUIElementAttribute).map { CFEqual($0, bar) } == true
            || !frontmost   // (a background window reports no cursor anywhere; only tests act on one)
        if text == page.absoluteString, hasCursor {
            press(36, pid: pid)   // Return
            done(true)
        } else if tries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { submit(bar, pid: pid, page: page, tries: tries - 1, done: done) }
        } else {
            done(false)
        }
    }

    /// Closes the front tab (⌘W) and opens the blocked page in a new one.
    private static func replaceFrontTab(pid: pid_t, appURL: URL?, with page: URL) {
        press(13, command: true, pid: pid)   // W
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            if let appURL {
                NSWorkspace.shared.open([page], withApplicationAt: appURL, configuration: config)
            } else {
                NSWorkspace.shared.open(page)
            }
        }
    }

    private static func press(_ key: CGKeyCode, command: Bool = false, pid: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            if command { e.flags = .maskCommand }
            e.postToPid(pid)
        }
    }

    // MARK: Accessibility helpers

    private static func value(_ e: AXUIElement, _ attribute: String) -> AnyObject? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attribute as CFString, &v) == .success else { return nil }
        return v
    }

    private static func element(_ e: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let v = value(e, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    // MARK: Debug (-firefoxProbe [pid])

    /// -firefoxProbe: whether Cadence may use Accessibility and, for each Firefox, whether the page it's on can be read.
    /// Only the host is printed, never the full address. Looks twice: the first look wakes Firefox up.
    static func probe(pid: pid_t?) -> String {
        var lines = ["accessibility allowed: \(allowed)"]
        let apps = NSWorkspace.shared.runningApplications.filter { handles($0.bundleIdentifier) && (pid == nil || $0.processIdentifier == pid) }
        for a in apps { _ = currentHost(pid: a.processIdentifier) }
        Thread.sleep(forTimeInterval: 1.5)
        for a in apps {
            let t = Date(), h = currentHost(pid: a.processIdentifier), p = parts(pid: a.processIdentifier)
            lines.append("\(a.bundleIdentifier ?? "?") pid \(a.processIdentifier): address bar \(p != nil), page \(p?.panels.flatMap(webArea) != nil), host \(h ?? "-"), \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        }
        if apps.isEmpty { lines.append("no Firefox running") }
        for (text, want) in [("youtube.com/watch?v=x", "youtube.com"), ("https://www.Reddit.com/r/a", "www.reddit.com"),
                             ("about:newtab", nil), ("how to cook rice", nil), ("http://user@x.example.org:8080/p", "x.example.org"),
                             ("view-source:https://news.ycombinator.com/", "news.ycombinator.com"), ("", nil)] as [(String, String?)] {
            let got = host(ofAddress: text)
            lines.append("parse \(got == want ? "ok" : "FAIL") \(text.debugDescription) → \(got ?? "nil")")
        }
        return lines.joined(separator: "\n")
    }
}
