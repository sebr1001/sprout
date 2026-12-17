import Foundation

/// A chat as stored in its folder's chat.json: the title and every question with its answer and attached files.
/// The transcript lives next to it in Transcript.txt, the files in Attachments.
public struct ChatRecord: Codable, Sendable, Equatable {
    public struct Turn: Codable, Sendable, Equatable {
        /// Requests other than a question, asked with a button.
        public enum Kind: String, Codable, Sendable {
            /// A summary of the lesson so far.
            case summary
            /// More points to say on the question of the last quick answer, ones not said yet.
            case more
        }

        public var asked: Date
        /// nil for a quick answer, where Claude finds the question in the conversation, and for the kinds below.
        public var question: String?
        /// nil for a quick answer or a typed question, which `question` tells apart. Not in chat.json then.
        public var kind: Kind?
        /// Names of the files in the chat's Attachments folder that came with this question.
        public var files: [String]
        public var answer: String

        public init(asked: Date, question: String?, kind: Kind? = nil, files: [String] = [], answer: String = "") {
            self.asked = wholeSeconds(asked)
            self.question = question
            self.kind = kind
            self.files = files
            self.answer = answer
        }

        /// A quick answer, which the More button continues.
        public var isQuickAnswer: Bool { question == nil && kind == nil }
    }

    public var title: String
    public var created: Date
    public var archived: Bool
    public var turns: [Turn]

    public init(title: String, created: Date, archived: Bool = false, turns: [Turn] = []) {
        self.title = title
        self.created = wholeSeconds(created)
        self.archived = archived
        self.turns = turns
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decoded(from data: Data) throws -> ChatRecord {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ChatRecord.self, from: data)
    }
}

/// chat.json keeps times to the second, so a chat reads back exactly as it was saved.
private func wholeSeconds(_ date: Date) -> Date { Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) }

/// Names for the folders and files Sprout creates, so they show up in Finder as typed.
public enum FileNames {
    /// Without slashes and colons, which Finder can't show, without a leading dot, which would hide it, and empty when
    /// nothing is left.
    public static func safe(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return String(cleaned.drop { $0 == "." }.prefix(100)).trimmingCharacters(in: .whitespaces)
    }

    /// `name`, or "name 2", "name 3" … when that is taken. A file keeps its extension at the end. Upper and lower case
    /// count as the same, as in Finder.
    public static func unique(_ name: String, taken: [String], isFile: Bool = false) -> String {
        let taken = Set(taken.map { $0.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        let ext = isFile ? (name as NSString).pathExtension : ""
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var number = 2
        while true {
            let candidate = "\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)")
            if !taken.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
    }
}
