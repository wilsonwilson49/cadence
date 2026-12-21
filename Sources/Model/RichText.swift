import Foundation

/// A note's formatted text: a flat list of blocks, one per paragraph. Same JSON as web/public/js/richtext.js.
struct RichBlock: Codable, Equatable {
    /// "p", "h1", "h2", "h3", "ul" (bulleted) or "ol" (numbered).
    var t = "p"
    /// How far a list item is indented (left out at 0).
    var l: Int?
    var r: [RichRun] = []

    var text: String { r.map(\.s).joined() }
    var isBlank: Bool { t == "p" && r.isEmpty }

    init(_ t: String = "p", _ text: String = "", level: Int? = nil) { self.t = t; l = level; r = text.isEmpty ? [] : [RichRun(s: text)] }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = c.value(.t, "p"); l = c.value(.l, nil as Int?); r = c.value(.r, [])
    }
}

/// Text with one kind of formatting: b(old), i(talic), u(nderline), k (strikethrough), m (highlight) and a (link).
struct RichRun: Codable, Equatable {
    var s = ""
    var b: Bool?
    var i: Bool?
    var u: Bool?
    var k: Bool?
    var m: Bool?
    var a: String?

    init(s: String) { self.s = s }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        s = c.value(.s, ""); b = c.value(.b, nil as Bool?); i = c.value(.i, nil as Bool?); u = c.value(.u, nil as Bool?)
        k = c.value(.k, nil as Bool?); m = c.value(.m, nil as Bool?); a = c.value(.a, nil as String?)
    }
}

extension Array where Element == RichBlock {
    /// The plain text, for search, previews and older versions of the app.
    var plainText: String {
        var blocks = self
        while let z = blocks.last, z.isBlank { blocks.removeLast() }
        return blocks.map(\.text).joined(separator: "\n")
    }
}

#if DEBUG
extension RichBlock {
    /// Demo data for screenshots.
    static var demo: [RichBlock] {
        var line = RichBlock("p", "Moles and molar mass come first: "), bold = RichRun(s: "6.02 × 10²³"), end = RichRun(s: " particles in one mole. See "), link = RichRun(s: "the worksheet")
        bold.b = true; bold.m = true; link.a = "https://example.com/worksheet"; end.i = true
        line.r += [bold, end, link]
        return [RichBlock("h1", "What’s on the test"), line, RichBlock("ol", "Balance the equation"), RichBlock("ol", "Find the limiting reagent"), RichBlock("ul", "compare moles, not grams", level: 1), RichBlock("ol", "Percent yield"),
                RichBlock("h2", "Ask in class"), RichBlock("p", "Ask Ms. Park about #14")]
    }
}
#endif
