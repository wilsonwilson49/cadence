import AppKit
import SwiftUI

/// The full-screen cover behind the walls and Strict reminders. While one is up:
/// - every screen is covered by an opaque window above other apps' windows, full-screen apps, the Dock and the menu
///   bar, on every Space. A screen plugged in meanwhile is covered too, and the wall moves if its screen goes away.
/// - Cadence stays in front: ⌘-Tab, the Dock, the menu bar and ⌘H are turned off, and an app that comes forward
///   anyway (from Mission Control, a notification or Spotlight) is sent back behind the cover right away.
/// - ⌥⌘Q still quits Cadence completely, and logging out and shutting down still work.
/// Test copies (-noBlock) still draw the cover but leave app switching alone.
@MainActor
final class ScreenCover {
    private struct Cover {
        let window: CoverPanel
        var screen: CGDirectDisplayID
        let isMain: Bool
    }

    static let level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
    static let color = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 1)
    /// Kiosk options while a cover is up (only possible while Cadence is the active app).
    private static let options: NSApplication.PresentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]
    /// Covers up right now (a wall and a Strict reminder can overlap); the options go when the last one does.
    private static var live = 0
    private static var savedOptions: NSApplication.PresentationOptions = []
    /// Apps that are never pushed back: the system's own password and login prompts.
    private static let exempt: Set<String> = ["com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.coreservices.uiagent",
                                              "com.apple.UserNotificationCenter", "com.apple.ScreenSaver.Engine"]

    private var covers: [Cover] = []
    private var main: AnyView
    private var other: (@escaping () -> Void) -> AnyView
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timer: Timer?
    private var pushPending = false
    private var counted = false
    private var takesOver: Bool { !LaunchOptions.has("-noBlock") }

    var isUp: Bool { !covers.isEmpty }

    /// `main` is the wall itself; `other` is what the other screens show, with a way to move the wall there.
    init(main: AnyView, other: @escaping (_ moveHere: @escaping () -> Void) -> AnyView) {
        self.main = main
        self.other = other
    }

    func show() {
        guard !isUp, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        covers = [Cover(window: makeWindow(main), screen: Self.id(screen), isMain: true)]
        layout()
        if !counted { counted = true; Self.live += 1 }
        watch()
        takeOver()
    }

    /// New content on the same windows (the next reflection), so the cover doesn't drop for a moment in between.
    func update(main: AnyView, other: @escaping (_ moveHere: @escaping () -> Void) -> AnyView) {
        self.main = main
        self.other = other
        for c in covers {
            c.window.contentView = Self.host(c.isMain ? main : otherView(for: c.window))
        }
        layout()
        focusWall()
    }

    func hide() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        timer?.invalidate(); timer = nil
        covers.forEach { $0.window.orderOut(nil) }
        covers = []
        if counted {
            counted = false
            Self.live -= 1
            if Self.live == 0 && takesOver && NSApp.presentationOptions == Self.options { NSApp.presentationOptions = Self.savedOptions }
        }
    }

    // MARK: Windows

    private var mainWindow: CoverPanel? { covers.first(where: \.isMain)?.window }

    static func id(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func makeWindow(_ content: AnyView) -> CoverPanel {
        // A non-activating panel shows over other apps' full-screen Spaces and takes typing even when macOS
        // doesn't let Cadence become the active app.
        let w = CoverPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        w.level = Self.level
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.isOpaque = true
        w.backgroundColor = Self.color
        w.hasShadow = false
        w.animationBehavior = .none
        w.contentView = Self.host(content)
        #if DEBUG
        if Self.invisibleForTests { w.level = .normal; w.alphaValue = 0; w.ignoresMouseEvents = true }
        #endif
        return w
    }

    /// The window stays the size of its screen whatever the content would like: the hosting view adds no size
    /// constraints (otherwise AppKit shrinks the cover to the content's size when the screens change).
    private static func host(_ v: AnyView) -> NSView {
        let h = NSHostingView(rootView: AnyView(v.frame(maxWidth: .infinity, maxHeight: .infinity)))
        h.sizingOptions = []
        return h
    }

    private var misplaced: Bool {
        let screens = NSScreen.screens
        return screens.count != covers.count || covers.contains { c in
            !c.window.isVisible || screens.first(where: { Self.id($0) == c.screen })?.frame != c.window.frame
        }
    }

    private func otherView(for w: NSWindow) -> AnyView {
        other { [weak self, weak w] in
            guard let self, let w else { return }
            self.moveWall(to: w)
        }
    }

    /// Puts the wall on the screen of `w` (one of the other screens' covers), and that cover where the wall was.
    private func moveWall(to w: NSWindow) {
        guard let i = covers.firstIndex(where: { $0.window === w }), let m = covers.firstIndex(where: \.isMain) else { return }
        (covers[i].screen, covers[m].screen) = (covers[m].screen, covers[i].screen)
        layout()
        focusWall()
    }

    /// One cover per screen, the wall on its screen (or the main screen if that one went away), each the size of its screen.
    private func layout() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let ids = screens.map(Self.id)
        if let m = covers.firstIndex(where: \.isMain), !ids.contains(covers[m].screen) {
            covers[m].screen = Self.id(NSScreen.main ?? screens[0])
        }
        let wallScreen = covers.first(where: \.isMain)?.screen
        covers.removeAll { c in
            let drop = !c.isMain && (!ids.contains(c.screen) || c.screen == wallScreen)
            if drop { c.window.orderOut(nil) }
            return drop
        }
        for s in screens where !covers.contains(where: { $0.screen == Self.id(s) }) {
            let w = makeWindow(AnyView(EmptyView()))
            w.contentView = Self.host(otherView(for: w))
            covers.append(Cover(window: w, screen: Self.id(s), isMain: false))
        }
        for c in covers {
            if let s = screens.first(where: { Self.id($0) == c.screen }) { c.window.setFrame(s.frame, display: true) }
        }
        front()
    }

    private func front() {
        covers.forEach { $0.window.orderFrontRegardless() }
        if NSApp.keyWindow == nil || !NSApp.isActive { focusWall() }
    }

    /// Typing goes to the wall. A test copy (-noBlock) never takes the keyboard from the app you're using.
    private func focusWall() {
        if takesOver || NSApp.isActive { mainWindow?.makeKey() }
    }

    // MARK: Staying in front

    private func takeOver() {
        if takesOver && !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        applyOptions()
        focusWall()
    }

    private func applyOptions() {
        guard takesOver, NSApp.isActive, NSApp.presentationOptions != Self.options else { return }
        if Self.live == 1 { Self.savedOptions = NSApp.presentationOptions }
        NSApp.presentationOptions = Self.options
    }

    /// Another app came forward: send it back (at most a few times a second, so two apps can't fight forever).
    private func pushBack() {
        guard !pushPending else { return }
        pushPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pushPending = false
                guard self.isUp else { return }
                self.front()
                self.takeOver()
            }
        }
    }

    private static func shouldPushBack(_ app: NSRunningApplication?) -> Bool {
        guard let app, app != NSRunningApplication.current, app.activationPolicy == .regular else { return false }
        return !exempt.contains(app.bundleIdentifier ?? "")
    }

    private func watch() {
        guard observers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter, nc = NotificationCenter.default
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (Notification) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { n in MainActor.assumeIsolated { act(n) } }))
        }
        on(ws, NSWorkspace.didActivateApplicationNotification) { [weak self] n in
            guard let self, self.takesOver else { return }
            if Self.shouldPushBack(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication) { self.pushBack() }
        }
        on(ws, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] _ in self?.front() }
        on(nc, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in
            self?.layout()
            // AppKit moves windows around after screen changes too; have the last word.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { if let self, self.isUp, self.misplaced { self.layout() } } }
        }
        on(nc, NSApplication.didBecomeActiveNotification) { [weak self] _ in self?.applyOptions() }
        // A safety net for anything the notifications miss: a cover that got hidden, or another app in front.
        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isUp else { return }
                if self.misplaced { self.layout() }
                if self.takesOver, !NSApp.isActive, Self.shouldPushBack(NSWorkspace.shared.frontmostApplication) { self.pushBack() }
            }
        }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

#if DEBUG
extension ScreenCover {
    /// -coverTest: invisible, click-through covers at the normal level, so the test never blocks a screen.
    static var invisibleForTests = false
    var testCovers: [(frame: NSRect, screen: CGDirectDisplayID, isMain: Bool, visible: Bool)] {
        covers.map { ($0.window.frame, $0.screen, $0.isMain, $0.window.isVisible) }
    }
    var testWindows: [CoverPanel] { covers.map(\.window) }
    func testMoveWall(to i: Int) { moveWall(to: covers[i].window) }
    /// As if the wall's screen were unplugged.
    func testLoseWallScreen() {
        if let m = covers.firstIndex(where: \.isMain) { covers[m].screen = 999_999 }
        layout()
    }
}
#endif

/// A cover window. It can take typing (the wall's answer fields), and ⌥⌘Q quits Cadence completely from it even when
/// another app owns the menu bar.
final class CoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    /// Covers can sit over the menu bar and the Dock; AppKit would otherwise push them inside the visible area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == [.command, .option], e.charactersIgnoringModifiers?.lowercased() == "q" {
            MainActor.assumeIsolated { StayRunning.quitCompletely() }
            return true
        }
        return super.performKeyEquivalent(with: e)
    }
}

/// What the screens without the wall show.
struct CoverNote: View {
    let text: String
    let moveHere: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(text).font(Theme.heading(26)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Show It on This Screen", action: moveHere).controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
    }
}
