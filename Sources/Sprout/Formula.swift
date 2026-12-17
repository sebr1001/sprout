import AppKit
import SwiftMath
import SwiftUI
import SproutCore

/// An answer as one piece of text: Claude's Markdown, inline only, with its formulas typeset by SwiftMath where they
/// stand, so the text can still be selected as a whole.
struct AnswerText: View {
    let markdown: String
    @Environment(\.colorScheme) private var colorScheme

    /// The size of the reading column's font, which formulas match.
    static let fontSize = 20.0

    var body: some View {
        let pieces = MathText.pieces(markdown)
        if !pieces.contains(where: { if case .math = $0 { true } else { false } }) {
            Text(Self.rendered(markdown))
        } else {
            text(pieces)
        }
    }

    /// Formulas stand in the Markdown as characters from the private use area, one each, so Markdown around them,
    /// such as bold, still works; then each such character becomes its picture.
    private func text(_ pieces: [MathText.Piece]) -> Text {
        var marked = ""
        var formulas: [(latex: String, display: Bool)] = []
        var breakAfter = false
        for piece in pieces {
            switch piece {
            case .text(let text):
                if breakAfter, !text.hasPrefix("\n") { marked += "\n" }
                marked += text
                breakAfter = false
            case .math(let latex, let display):
                guard let mark = Unicode.Scalar(Self.firstMark + UInt32(formulas.count)) else { continue }
                // A formula on a line of its own gets that line.
                if (display || breakAfter), !marked.isEmpty, !marked.hasSuffix("\n") { marked += "\n" }
                marked.unicodeScalars.append(mark)
                formulas.append((latex, display))
                breakAfter = display
            }
        }
        let attributed = Self.rendered(marked)
        var parts: [Text] = []
        var start = attributed.startIndex
        var index = start
        let dark = colorScheme == .dark
        while index < attributed.endIndex {
            let scalar = attributed.characters[index].unicodeScalars.first!.value
            let next = attributed.characters.index(after: index)
            if scalar >= Self.firstMark, Int(scalar - Self.firstMark) < formulas.count {
                if start < index { parts.append(Text(AttributedString(attributed[start..<index]))) }
                let formula = formulas[Int(scalar - Self.firstMark)]
                parts.append(Self.formula(formula.latex, display: formula.display, dark: dark))
                start = next
            }
            index = next
        }
        if start < attributed.endIndex { parts.append(Text(AttributedString(attributed[start..<attributed.endIndex]))) }
        return parts.reduce(Text(verbatim: "")) { Text("\($0)\($1)") }
    }

    private static let firstMark: UInt32 = 0xE000

    /// A typeset formula, sitting on the baseline of the text around it; its LaTeX when SwiftMath can't read it.
    private static func formula(_ latex: String, display: Bool, dark: Bool) -> Text {
        guard let typeset = Formula.typeset(latex, display: display, dark: dark, size: fontSize) else {
            return Text(verbatim: display ? "\\[\(latex)\\]" : "\\(\(latex)\\)")
        }
        return Text(Image(typeset.image, scale: typeset.scale, label: Text(verbatim: latex))).baselineOffset(-typeset.descent)
    }

    /// Claude's Markdown, inline only: bold, links and line breaks. List dashes stay as typed, so they become bullets.
    static func rendered(_ markdown: String) -> AttributedString {
        let bulleted = markdown.replacing(#/^([ \t]*)[-*] /#.anchorsMatchLineEndings()) { $0.1 + "• " }
        return (try? AttributedString(markdown: bulleted, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(markdown)
    }
}

/// Formulas typeset with SwiftMath into pictures, kept so that an answer coming in doesn't typeset them again.
@MainActor
enum Formula {
    struct Typeset {
        let image: CGImage
        let scale: CGFloat
        /// How far the formula reaches below its baseline, in points.
        let descent: CGFloat
    }

    private static var done: [String: Typeset?] = [:]

    static func typeset(_ latex: String, display: Bool, dark: Bool, size: CGFloat) -> Typeset? {
        let key = "\(display) \(dark) \(size) \(latex)"
        if let typeset = done[key] { return typeset }
        var math = MathImage(latex: latex, fontSize: size, textColor: Palette.textColor(dark: dark),
                             labelMode: display ? .display : .text, textAlignment: .left)
        // A sans-serif math font, close to the answers' Avenir Next.
        math.font = .firaFont
        let (error, image, layout) = math.asImage()
        var typeset: Typeset?
        if error == nil, let image, let layout, image.size.width > 0, image.size.height > 0 {
            let scale = max(2, NSScreen.main?.backingScaleFactor ?? 2)
            typeset = bitmap(image, scale: scale).map { Typeset(image: $0, scale: scale, descent: layout.descent) }
        }
        done[key] = typeset
        return typeset
    }

    /// Draws the picture sharp for the screen.
    private static func bitmap(_ image: NSImage, scale: CGFloat) -> CGImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((image.size.width * scale).rounded(.up)),
                                         pixelsHigh: Int((image.size.height * scale).rounded(.up)), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.current?.flushGraphics()
        return rep.cgImage
    }
}
