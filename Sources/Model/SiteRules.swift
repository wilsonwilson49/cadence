import Foundation

/// Which websites the Mac blocks: a blocked domain covers its subdomains (youtube.com blocks m.youtube.com), and an
/// allowed domain always opens, even inside a blocked one (allow music.youtube.com while youtube.com is blocked).
/// Same rules as `siteBlocked` / `siteDomain` in web/public/js/model.js.
enum SiteRules {
    /// "https://www.YouTube.com/watch?v=1" → "youtube.com"; nil if it isn't a domain.
    static func domain(_ raw: String) -> String? {
        var d = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let host = URL(string: d.contains("://") ? d : "https://" + d)?.host { d = host }
        if d.hasPrefix("www.") { d = String(d.dropFirst(4)) }
        return !d.isEmpty && d.contains(".") && !d.contains(" ") ? d : nil
    }

    static func covers(_ site: String, _ host: String) -> Bool { host == site || host.hasSuffix("." + site) }

    /// The blocked site `host` falls under, unless an allowed site lets it through.
    static func blocked(_ host: String, blocked: [String], allowed: [String]) -> String? {
        let h = host.lowercased()
        func clean(_ l: [String]) -> [String] { l.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        guard let site = clean(blocked).first(where: { covers($0, h) }) else { return nil }
        return clean(allowed).contains { covers($0, h) } ? nil : site
    }
}
