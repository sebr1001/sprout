import Foundation

/// A subject's own settings, as stored in its folder's subject.json.
public struct SubjectRecord: Codable, Sendable, Equatable {
    /// The language people speak in this subject's lessons, as a locale such as "en_US"; nil for the language chosen
    /// in Settings.
    public var language: String?

    public init(language: String? = nil) {
        self.language = language
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decoded(from data: Data) throws -> SubjectRecord {
        try JSONDecoder().decode(SubjectRecord.self, from: data)
    }
}
