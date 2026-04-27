import Foundation

enum HTMLText {
    /// Convert a lightweight HTML fragment (the `<p>`, `<br>`, `<em>`, etc.
    /// that AudiobookShelf descriptions contain) to plain text with
    /// paragraph breaks preserved. We don't need a full HTML parser — just
    /// enough to stop raw tags from bleeding into the UI.
    static func plainText(from html: String) -> String {
        var s = html

        // Normalize block-level break tags to paragraph breaks *before*
        // tag-stripping so we don't collapse everything onto one line.
        let paragraphTags = ["</p>", "</P>", "<br>", "<br/>", "<br />", "<BR>", "<BR/>", "<BR />"]
        for tag in paragraphTags {
            s = s.replacingOccurrences(of: tag, with: "\n\n")
        }

        // Strip remaining tags.
        if let re = try? NSRegularExpression(pattern: "<[^>]+>", options: []) {
            let range = NSRange(s.startIndex..., in: s)
            s = re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
        }

        // Decode the entities we actually see from ABS.
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&hellip;", "…"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&ldquo;", "\u{201C}"), ("&rdquo;", "\u{201D}"),
            ("&lsquo;", "\u{2018}"), ("&rsquo;", "\u{2019}"),
        ]
        for (entity, replacement) in entities {
            s = s.replacingOccurrences(of: entity, with: replacement)
        }

        // Collapse runs of 3+ blank lines down to a single paragraph break and
        // trim leading/trailing whitespace.
        while s.contains("\n\n\n") { s = s.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension String {
    /// Returns `self` with light HTML tags/entities converted to plain text.
    var htmlStripped: String { HTMLText.plainText(from: self) }
}
