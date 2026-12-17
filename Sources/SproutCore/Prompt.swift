import Foundation

/// The message Sprout sends to Claude next to its instructions: the transcript first, the task last.
public enum Prompt {
    /// Earlier questions and answers Claude gets, the newest kept.
    public static let historyLimit = 50

    /// With `question` nil, Claude answers the latest question in the conversation (Quick Answer), or with `kind`
    /// summarizes the lesson or adds points to its last quick answer. Earlier turns of the chat go along, so a
    /// follow-up such as "shorter, please" works. `files` names the attached files in the order they are sent, oldest
    /// first; `newFiles` came with this request. `now` is the date and time, which Claude needs for "this week" and for
    /// web searches.
    public static func request(transcript: String, history: [ChatRecord.Turn] = [], files: [String] = [],
                               newFiles: [String] = [], question: String? = nil, kind: ChatRecord.Turn.Kind? = nil,
                               now: String? = nil) -> String {
        var parts = now.map { ["It is \($0) now."] } ?? []
        parts += ["Transcript, oldest line first:", transcript.isEmpty ? "(Nothing heard yet.)" : transcript]
        let earlier = history.suffix(historyLimit).filter { !$0.answer.isEmpty }
        if !earlier.isEmpty {
            parts.append("Earlier in this chat, oldest first:")
            parts += earlier.map { turn in
                asked(turn)
                    + (turn.files.isEmpty ? "" : "\nFiles: " + turn.files.joined(separator: ", "))
                    + "\nYour answer: " + turn.answer
            }
        }
        if !files.isEmpty {
            parts.append("Attached files, in this order: " + files.joined(separator: ", ")
                + (newFiles.isEmpty ? "" : ". New with this request: " + newFiles.joined(separator: ", ")))
        }
        if let question {
            parts.append("Question from the person using Sprout: \(question)")
        } else if kind == .summary {
            parts.append("Lesson summary: summarize this lesson so far.")
        } else if kind == .more {
            parts.append("More points: add points the person could say on the question of your most recent quick answer, ones not said yet.")
        } else {
            parts.append(newFiles.isEmpty
                ? "Quick answer: answer the most recent question asked in the conversation."
                : "Quick answer: answer the most recent question asked in the conversation or shown in the new files.")
        }
        return parts.joined(separator: "\n\n")
    }

    /// What an earlier turn asked for, as Claude sees it in the history.
    private static func asked(_ turn: ChatRecord.Turn) -> String {
        switch turn.kind {
        case .summary: "Lesson summary request."
        case .more: "More points request."
        case nil: turn.question.map { "Question: \($0)" } ?? "Quick answer request."
        }
    }
}

/// What Sprout writes to Claude Code's stdin with `--input-format stream-json`: one user message with the
/// attached files as image and document blocks, then the text.
public enum ClaudeInput {
    public struct File: Sendable {
        /// image/png, image/jpeg, image/gif, image/webp or application/pdf, the types Claude reads.
        public var mediaType: String
        public var data: Data
        public var name: String

        public init(mediaType: String, data: Data, name: String) {
            self.mediaType = mediaType
            self.data = data
            self.name = name
        }
    }

    public static func message(text: String, files: [File]) -> Data {
        var content: [[String: Any]] = files.map { file in
            let source: [String: Any] = ["type": "base64", "media_type": file.mediaType, "data": file.data.base64EncodedString()]
            return file.mediaType == "application/pdf"
                ? ["type": "document", "source": source, "title": file.name]
                : ["type": "image", "source": source]
        }
        content.append(["type": "text", "text": text])
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
        // Only strings, arrays and dictionaries, which always serialize.
        return (try! JSONSerialization.data(withJSONObject: message)) + Data("\n".utf8)
    }
}
