import Foundation

/// What the microphone heard in one chat, as text. A chat keeps all of it; Claude gets the newest part.
public struct Transcript: Sendable {
    public struct Line: Sendable, Equatable {
        public var text: String
        /// When the speech recognizer finished the line, a moment after it was said.
        public var time: Date

        public init(text: String, time: Date) {
            self.text = text
            self.time = time
        }
    }

    /// Most tokens of transcript Claude gets, about ten hours of steady talking. It leaves room in a 200,000-token
    /// context for the files, the earlier answers and the reply. Older lines stay in the chat but are left out.
    public static let tokenLimit = 100_000

    /// Tokens of `text`, estimated on the high side: German averages a little over three characters per token.
    static func tokens(_ text: String) -> Int { text.isEmpty ? 0 : text.count / 3 + 1 }

    public private(set) var lines: [Line]
    /// Words the recognizer is still working on. They become a line once it is sure of them.
    public var pending = ""
    /// What is being said right now and isn't in a line yet, as dictation writes it: for the screen only, never for
    /// Claude.
    public var live = ""
    private var lineWords: Int

    public init(lines: [Line] = []) {
        self.lines = lines
        lineWords = lines.reduce(0) { $0 + Self.words($1.text) }
    }

    /// Adds a finished line and returns it; nil when there was nothing to add.
    @discardableResult
    public mutating func add(_ text: String, at time: Date) -> Line? {
        // One line per utterance, also in Transcript.txt.
        let text = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let line = Line(text: text, time: time)
        lines.append(line)
        lineWords += Self.words(text)
        return line
    }

    public var wordCount: Int { lineWords + Self.words(pending) }

    /// The text Claude gets: one line per utterance, oldest first, each starting with how long ago it was said.
    /// Past `tokenLimit` tokens, the oldest lines are left out. Without `includingPending`, the words still being
    /// recognized are left out too: the recognizer's first guess at them shows on screen, its final words go to Claude.
    public func text(at now: Date, tokenLimit: Int = Self.tokenLimit, includingPending: Bool = true) -> String {
        var rows: [String] = []
        let pending = includingPending ? pending.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if !pending.isEmpty { rows.append("[\(Self.ago(0))] \(pending)") }
        var tokens = Self.tokens(pending)
        for line in lines.reversed() {
            tokens += Self.tokens(line.text)
            if tokens > tokenLimit {
                rows.append("(Earlier lines left out.)")
                break
            }
            rows.append("[\(Self.ago(now.timeIntervalSince(line.time)))] \(line.text)")
        }
        return rows.reversed().joined(separator: "\n")
    }

    // MARK: Transcript.txt

    /// A line as stored in the chat's Transcript.txt, readable in any text editor: "2026-12-15 14:30:12  text".
    public static func fileLine(_ line: Line) -> String {
        stamp.string(from: line.time) + "  " + line.text + "\n"
    }

    /// The lines of a Transcript.txt; rows that don't start with a time are skipped.
    public static func lines(fromFile file: String) -> [Line] {
        file.split(separator: "\n").compactMap { row in
            guard let time = stamp.date(from: String(row.prefix(19))) else { return nil }
            let text = row.dropFirst(19).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : Line(text: text, time: time)
        }
    }

    /// In the Mac's time zone, as people read it.
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func ago(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds))
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d ago", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d ago", seconds / 60, seconds % 60)
    }

    static func words(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
}
