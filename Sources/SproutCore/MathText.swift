import Foundation

/// Formulas in Claude's answers, written in LaTeX: between \( and \) or single dollar signs within a line, between
/// \[ and \] or double dollar signs on a line of their own.
public enum MathText {
    public enum Piece: Equatable, Sendable {
        case text(String)
        /// `display` for a formula on a line of its own.
        case math(String, display: Bool)
    }

    /// The text cut into plain text and formulas. A formula that isn't closed yet, as while an answer comes in, stays
    /// text. A dollar sign counts only as in Pandoc: "$x$" is a formula, "$5 and $10" is not.
    public static func pieces(_ text: String) -> [Piece] {
        var pieces: [Piece] = []
        var plain = ""
        var index = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            // An escaped dollar sign is a dollar sign.
            if rest.hasPrefix("\\$") {
                plain += "\\$"
                index = text.index(index, offsetBy: 2)
                continue
            }
            if let (latex, end, display) = formula(at: rest) {
                if !plain.isEmpty { pieces.append(.text(plain)) }
                plain = ""
                pieces.append(.math(latex, display: display))
                index = end
                continue
            }
            plain.append(text[index])
            index = text.index(after: index)
        }
        if !plain.isEmpty { pieces.append(.text(plain)) }
        return pieces
    }

    /// The formula that starts right at the beginning of `text`, and where it ends.
    private static func formula(at text: Substring) -> (String, String.Index, Bool)? {
        for (open, close, display) in [("$$", "$$", true), ("\\[", "\\]", true), ("\\(", "\\)", false)] where text.hasPrefix(open) {
            let start = text.index(text.startIndex, offsetBy: open.count)
            guard let end = text[start...].range(of: close) else { return nil }
            let latex = text[start..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return latex.isEmpty ? nil : (latex, end.upperBound, display)
        }
        guard text.hasPrefix("$") else { return nil }
        let start = text.index(after: text.startIndex)
        // After the opening dollar sign comes no space; the formula stays on one line.
        guard start < text.endIndex, !text[start].isWhitespace else { return nil }
        var index = start
        while index < text.endIndex, !text[index].isNewline {
            if text[index] == "\\" {
                index = text.index(index, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
                continue
            }
            if text[index] == "$" {
                let after = text.index(after: index)
                // Before the closing dollar sign comes no space, and after it no digit.
                if !text[text.index(before: index)].isWhitespace, after == text.endIndex || !text[after].isNumber {
                    return (String(text[start..<index]), after, false)
                }
            }
            index = text.index(after: index)
        }
        return nil
    }
}
