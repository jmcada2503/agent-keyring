import Foundation

enum CleanText {
    /// Removes control characters, line breaks, invisible characters and direction changes; joins runs of spaces; shortens.
    static func clean(_ s: String, limit: Int) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars.prefix(limit * 8) {
            switch c.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: if c.properties.isWhitespace { out.append(" ") }
            case .format, .privateUse, .surrogate, .unassigned: break
            case .spaceSeparator: out.append(" ")
            default: out.append(c)
            }
        }
        let joined = String(out).split(separator: " ").joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "…" : joined
    }
}
