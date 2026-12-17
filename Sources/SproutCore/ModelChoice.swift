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

    /// The output of `agy models`: one model per line, its id, then after a tab its name, such as
    /// "gemini-4-hydrogen-high\tGemini 4 Hydrogen (High)". Google's docs show spaces there, so those count too.
    /// Orchestrator is left out: it plans coding work with two models. Each model comes once per thinking level, in no
    /// particular order, so the levels are sorted from least to most thinking.
    public static func antigravityList(_ text: String) -> [ModelChoice] {
        let models = text.split(separator: "\n").compactMap { line -> ModelChoice? in
            guard let gap = line.firstRange(of: "\t") ?? line.firstRange(of: "  ") else { return nil }
            let id = line[..<gap.lowerBound].trimmingCharacters(in: .whitespaces)
            let name = line[gap.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, !name.isEmpty, !id.contains(" "), !id.contains("orchestrator") else { return nil }
            return ModelChoice(id: id, name: name)
        }
        let levels = ["minimal", "low", "medium", "high", "xhigh", "max"]
        let base = { (id: String) in id.split(separator: "-").dropLast().joined(separator: "-") }
        let bases = models.map { base($0.id) }
        func key(_ index: Int) -> (Int, Int, Int) {
            let level = models[index].id.split(separator: "-").last.map(String.init) ?? ""
            return (bases.firstIndex(of: bases[index])!, levels.firstIndex(of: level) ?? levels.count, index)
        }
        return models.indices.sorted { key($0) < key($1) }.map { models[$0] }
    }
}
