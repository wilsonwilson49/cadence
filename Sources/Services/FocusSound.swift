import AppKit
import AVFoundation
import SwiftUI
import WebKit

/// Plays one colour at a time, fading in and out. It follows the focus session: on while one runs, off for pauses.
@MainActor
final class NoisePlayer: ObservableObject {
    static let shared = NoisePlayer()
    /// The colour playing now.
    @Published private(set) var playing: Noise?
    /// Listen: playing without a session, to try one out.
    @Published var listening = false { didSet { if oldValue != listening { follow() } } }
    @AppStorage("focusNoise") private var choice = ""
    @AppStorage("focusNoiseVolume") private var volume = 40.0
    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    private var made: (Noise, AVAudioPCMBuffer)?
    /// Being made (it takes a moment, so it's done off the main thread); played once it's ready, if it's still wanted.
    private var making: Noise?
    private var sessionOn = false
    private var fade: Timer?
    private var observer: NSObjectProtocol?

    /// -silent (scripted test runs): everything but the sound.
    private let mute = LaunchOptions.has("-silent")

    /// A session started, paused, resumed or ended.
    func session(on: Bool) { sessionOn = on; if on { listening = false }; follow() }

    /// Plays, changes or stops to fit the session, Listen and the colour chosen.
    func follow() {
        let want = sessionOn || listening ? Noise(rawValue: choice) : nil
        guard let want else { making = nil; stop(); return }
        if want == playing { making = nil; setVolume(); return }
        if want == making { return }
        if made?.0 == want { start(want); return }
        stop()
        making = want
        Task.detached(priority: .userInitiated) {
            let (l, r) = want.samples()
            await MainActor.run { [weak self] in
                guard let self, self.making == want, let b = Self.buffer(l, r) else { return }
                self.making = nil; self.made = (want, b)
                self.start(want)
            }
        }
    }

    private static let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)
    private static func buffer(_ l: [Float], _ r: [Float]) -> AVAudioPCMBuffer? {
        guard let format, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(l.count)), let d = b.floatChannelData else { return nil }
        b.frameLength = b.frameCapacity
        for i in 0..<l.count { d[0][i] = l[i]; d[1][i] = r[i] }
        return b
    }

    /// The slider (0…100) is squared, so it feels even.
    private var level: Float { mute ? 0 : Float(pow(max(0, min(100, volume)) / 100, 2) * 1.3) }
    func setVolume() { if playing != nil { ramp(to: level, over: 0.1) } }

    private func start(_ noise: Noise) {
        stopEngine()
        guard let format = Self.format, let buffer = made?.1 else { return }
        let e = AVAudioEngine(), p = AVAudioPlayerNode()
        e.attach(p); e.connect(p, to: e.mainMixerNode, format: format)
        p.volume = 0
        guard (try? e.start()) != nil else { return }
        p.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        p.play()
        engine = e; node = p; playing = noise
        ramp(to: level, over: 0.8)
        // Headphones in or out: the engine stops, so it's started again on the new output.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, let n = self.playing { self.start(n) } }
        }
    }

    private func stop() {
        guard playing != nil else { return }
        playing = nil
        ramp(to: 0, over: 0.5) { [weak self] in if self?.playing == nil { self?.stopEngine() } }
    }
    private func stopEngine() {
        fade?.invalidate(); fade = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        node?.stop(); engine?.stop(); node = nil; engine = nil
    }

    private func ramp(to target: Float, over seconds: Double, then: (() -> Void)? = nil) {
        fade?.invalidate()
        guard let node else { then?(); return }
        let from = node.volume, t0 = Date()
        fade = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                let k = Float(min(1, Date().timeIntervalSince(t0) / seconds))
                self?.node?.volume = from + (target - from) * k
                if k >= 1 { t.invalidate(); then?() }
            }
        }
    }
}

/// The music window: a YouTube player that never starts by itself. It's a window of its own, so it keeps playing on every
/// screen of Cadence, and it can't lead away to YouTube (links in it are ignored).
@MainActor
final class MusicWindow: NSObject, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate {
    static let shared = MusicWindow()
    private var window: NSWindow?
    private var web: WKWebView?

    /// `site`: the address YouTube is told it's on (it won't play without one).
    func open(_ m: FocusMusic, site: String) {
        guard let link = YouTubeLink(m.url) else { return }
        let w = window ?? make()
        w.title = m.title
        let src = link.embedURL.absoluteString.replacingOccurrences(of: "&", with: "&amp;")
        let html = """
        <!doctype html><meta charset="utf-8"><meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000}iframe{border:0;width:100%;height:100%;display:block}</style>
        <iframe src="\(src)" referrerpolicy="strict-origin-when-cross-origin" allow="encrypted-media; picture-in-picture" allowfullscreen></iframe>
        """
        var base = site.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "https://cadenceplanner.vercel.app" }
        if !base.hasPrefix("http") { base = "https://" + base }
        web?.loadHTMLString(html, baseURL: URL(string: base))
        if LaunchOptions.has("-noActivate") { w.orderBack(nil) } else { w.makeKeyAndOrderFront(nil) }
    }

    private func make() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 225), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 260, height: 230)   // YouTube's players are at least 200 × 200
        w.delegate = self
        w.collectionBehavior = [.fullScreenAuxiliary]
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let v = WKWebView(frame: w.contentLayoutRect, configuration: config)
        v.uiDelegate = self; v.navigationDelegate = self
        w.contentView = v
        if let s = NSScreen.main?.visibleFrame { w.setFrameOrigin(NSPoint(x: s.maxX - w.frame.width - 24, y: s.minY + 24)) }
        web = v; window = w
        return w
    }

    #if DEBUG
    /// -musicShot: what the player looks like, drawn to a file (a hidden window can't be captured).
    func snapshot(to file: String) {
        web?.takeSnapshot(with: nil) { image, error in
            if let d = image?.tiffRepresentation, let png = NSBitmapImageRep(data: d)?.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: file)) }
            else { try? "\(error.map { "\($0)" } ?? "no image")".write(toFile: file + ".txt", atomically: true, encoding: .utf8) }
        }
    }
    #endif

    /// Closing the window stops the music.
    func windowWillClose(_ notification: Notification) { web?.loadHTMLString("", baseURL: nil); window = nil; web = nil }

    // Nothing in the player opens another window or page.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.navigationType == .linkActivated ? .cancel : .allow
    }
}

/// Focus › Sound: noise and music. `compact`: while a session runs.
struct FocusSoundCard: View {
    var compact = false
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var focus: FocusEngine
    @ObservedObject private var player = NoisePlayer.shared
    @AppStorage("focusNoise") private var choice = ""
    @AppStorage("focusNoiseVolume") private var volume = 40.0
    @State private var url = ""
    @State private var name = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Sound", systemImage: "music.note").font(.app(.headline))
                if !compact { Text("Noise plays while a session runs, and stops for pauses.").font(.app(.caption)).foregroundStyle(.secondary) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 6)], alignment: .leading, spacing: 6) {
                chip(nil)
                ForEach(Noise.allCases) { chip($0) }
            }
            if let n = Noise(rawValue: choice) {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $volume, in: 0...100).frame(width: 140).onChange(of: volume) { _, _ in player.setVolume() }.accessibilityLabel("Noise volume")
                    if !focus.running { Button(player.listening ? "Stop" : "Listen") { player.listening.toggle() }.controlSize(.small) }
                    if !compact { Text(n.text).font(.app(.caption)).foregroundStyle(.secondary) }
                }
            }
            if !store.settings.focusMusic.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(store.settings.focusMusic) { m in
                        HStack(spacing: 4) {
                            Button { MusicWindow.shared.open(m, site: model.sync.serverURL) } label: { Label(m.title, systemImage: "play.rectangle").lineLimit(1) }
                                .help("Open the player. It starts when you press play in it.")
                            if !compact {
                                Button { store.settings.focusMusic.removeAll { $0.id == m.id } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
            if !compact {
                HStack {
                    TextField("Paste a YouTube link: a video, a live stream or a playlist", text: $url).textFieldStyle(.roundedBorder).onSubmit(add)
                    TextField("Name (optional)", text: $name).textFieldStyle(.roundedBorder).frame(width: 150).onSubmit(add)
                    Button("Add", action: add).disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let problem { Text(problem).font(.app(.caption)).foregroundStyle(.orange) }
                Text("The player comes from YouTube and is loaded only when you open it, in a small window. It does not start until you press play, and it plays until you close it.")
                    .font(.app(.caption)).foregroundStyle(.secondary)
            }
        }
        .padding(compact ? 0 : 14).frame(maxWidth: .infinity, alignment: .leading)
        .background { if !compact { RoundedRectangle(cornerRadius: Theme.radius).fill(Color(nsColor: .controlBackgroundColor)) } }
    }

    private func chip(_ n: Noise?) -> some View {
        let on = choice == (n?.rawValue ?? "")
        return Button {
            choice = n?.rawValue ?? ""
            if n == nil { player.listening = false }
            DispatchQueue.main.async { player.follow() }
        } label: {
            HStack(spacing: 6) {
                if let n { Circle().fill(n.color).overlay(Circle().strokeBorder(Color.primary.opacity(0.35))).frame(width: 10, height: 10) }
                Text(n?.title ?? "Off").fontWeight(on ? .semibold : .regular)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).tint(on ? Theme.accent : nil).help(n?.text ?? "No noise")
    }

    private func add() {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty else { return }
        guard let link = YouTubeLink(u) else { problem = "This is not a YouTube link. Copy it from the address bar or the Share button of a video or playlist."; return }
        problem = nil
        let t = name.trimmingCharacters(in: .whitespaces), n = store.settings.focusMusic.count + 1
        let m = FocusMusic(title: t.isEmpty ? (link.video == nil ? "Playlist \(n)" : "Music \(n)") : t, url: u)
        store.settings.focusMusic.append(m)
        url = ""; name = ""
        MusicWindow.shared.open(m, site: model.sync.serverURL)
    }
}
