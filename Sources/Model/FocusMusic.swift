import Foundation

/// Music kept for focus sessions: a YouTube link. Same JSON on the web.
struct FocusMusic: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var title: String
    var url: String
}

/// What a YouTube link points at. Same rules as parseYouTube / embedURL in web/public/js/noise.js.
struct YouTubeLink: Equatable {
    var video: String?
    var list: String?

    init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ s: String?, _ range: ClosedRange<Int>) -> String? {
            guard let s, range.contains(s.count), s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
            return s
        }
        if let v = matches(t, 11...11) { video = v; return }
        let lower = t.lowercased()
        guard let c = URLComponents(string: lower.hasPrefix("http://") || lower.hasPrefix("https://") ? t : "https://" + t), var host = c.host?.lowercased() else { return nil }
        for p in ["www.", "m.", "music."] where host.hasPrefix(p) { host = String(host.dropFirst(p.count)); break }
        let q = { (n: String) -> String? in c.queryItems?.first { $0.name == n }?.value }
        let path = c.path.split(separator: "/").map(String.init)
        list = matches(q("list"), 10...60)
        switch host {
        case "youtu.be": video = matches(path.first, 11...11)
        case "youtube.com", "youtube-nocookie.com":
            video = matches(q("v"), 11...11) ?? (path.count > 1 && ["embed", "live", "shorts", "v"].contains(path[0]) ? matches(path[1], 11...11) : nil)
        default: return nil
        }
        if video == nil && list == nil { return nil }
    }

    /// The player's address. It never starts by itself.
    var embedURL: URL {
        var c = URLComponents(string: "https://www.youtube-nocookie.com/embed/\(video ?? "videoseries")")!
        c.queryItems = [URLQueryItem(name: "autoplay", value: "0"), URLQueryItem(name: "rel", value: "0"), URLQueryItem(name: "playsinline", value: "1")]
            + (list.map { [URLQueryItem(name: "list", value: $0)] } ?? [])
        return c.url!
    }
}
