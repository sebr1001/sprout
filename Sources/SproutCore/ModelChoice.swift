import Foundation

/// A model that a subscription offers, as Settings lists it.
public struct ModelChoice: Hashable, Identifiable, Sendable {
    /// What the command-line tool takes, such as claude-opus-5-5 or gpt-6-luna.
    public var id: String
    public var name: String
    /// The thinking levels it takes, as `--effort` names them. Empty when the model's name includes one, as with Gemini.
    public var efforts: [String]
    public var defaultEffort: String?

    public init(id: String, name: String, efforts: [String] = [], defaultEffort: String? = nil) {
        self.id = id
        self.name = name
        self.efforts = efforts
        self.defaultEffort = defaultEffort
    }

    /// The output of `codex debug models`: the catalog of the signed-in ChatGPT plan. Only the models Codex's own
    /// picker shows, in its order; the hidden ones are legacy or for Codex's internal use.
    public static func codexCatalog(_ json: String) -> [ModelChoice] {
        let catalog = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        let models = catalog?["models"] as? [[String: Any]] ?? []
        return models
            .filter { $0["visibility"] as? String == "list" }
            .sorted { ($0["priority"] as? Int ?? .max) < ($1["priority"] as? Int ?? .max) }
            .compactMap { model in
                guard let slug = model["slug"] as? String else { return nil }
                let levels = model["supported_reasoning_levels"] as? [[String: Any]] ?? []
                return ModelChoice(id: slug, name: model["display_name"] as? String ?? slug,
                                   efforts: levels.compactMap { $0["effort"] as? String },
                                   defaultEffort: model["default_reasoning_level"] as? String)
            }
    }

    /// The output of `agy models`: one model per line, its id, then after two or more spaces its name, such as
    /// "gemini-4-neon-high   Gemini 4 Neon (High)". Orchestrator is left out: it plans coding work with two models.
    public static func antigravityList(_ text: String) -> [ModelChoice] {
        text.split(separator: "\n").compactMap { line in
            guard let gap = line.firstRange(of: "  ") else { return nil }
            let id = line[..<gap.lowerBound].trimmingCharacters(in: .whitespaces)
            let name = line[gap.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, !name.isEmpty, !id.contains(" "), !id.contains("orchestrator") else { return nil }
            return ModelChoice(id: id, name: name)
        }
    }
}
