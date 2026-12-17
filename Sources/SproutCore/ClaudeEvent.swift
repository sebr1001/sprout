import Foundation

/// One line of `claude -p --output-format stream-json --include-partial-messages`, as far as Sprout cares, or of
/// Codex's and the Antigravity CLI's JSON output, read with `parseCodex` and `parseAntigravity`.
public enum ClaudeEvent: Equatable, Sendable {
    /// The next piece of the answer.
    case text(String)
    /// Claude searches the web for this query. Text written before a search was only a preamble.
    case searching(String)
    /// Claude opens this page.
    case reading(String)
    /// The run ended with this whole answer.
    case done(String)
    /// The run ended without an answer; Claude Code says why, for example "Not logged in · Please run /login".
    case failed(String)

    /// nil for the lines Sprout ignores: setup, thinking, usage and so on.
    public static func parse(_ line: String) -> ClaudeEvent? {
        guard let json = object(line) else { return nil }
        switch json["type"] as? String {
        case "stream_event":
            guard let event = json["event"] as? [String: Any], event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return nil }
            return .text(text)
        case "assistant":
            // The whole message, once Claude has decided on a tool; the text in it already came as deltas.
            let blocks = (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            guard let tool = blocks.first(where: { $0["type"] as? String == "tool_use" }),
                  let input = tool["input"] as? [String: Any] else { return nil }
            switch tool["name"] as? String {
            case "WebSearch": return .searching(input["query"] as? String ?? "")
            case "WebFetch": return .reading(input["url"] as? String ?? "")
            default: return nil
            }
        case "result":
            let result = json["result"] as? String ?? ""
            // Some errors arrive as subtype "success", so is_error counts too.
            if json["is_error"] as? Bool == true || json["subtype"] as? String != "success" {
                return .failed(result.isEmpty ? "Claude stopped (\(json["subtype"] as? String ?? "unknown reason"))." : result)
            }
            return .done(result)
        default:
            return nil
        }
    }

    /// One line of `codex app-server`, started with `CodexServer`: the answer in pieces, then the whole turn.
    public static func parseCodex(_ line: String) -> ClaudeEvent? {
        guard let json = object(line) else { return nil }
        let params = json["params"] as? [String: Any] ?? [:]
        let item = params["item"] as? [String: Any] ?? [:]
        switch json["method"] as? String {
        case "item/agentMessage/delta":
            return (params["delta"] as? String).map(ClaudeEvent.text)
        case "item/started" where item["type"] as? String == "webSearch":
            let action = item["action"] as? [String: Any] ?? [:]
            if action["type"] as? String == "openPage" { return .reading(action["url"] as? String ?? "") }
            return .searching(item["query"] as? String ?? action["query"] as? String ?? "")
        case "turn/completed":
            let turn = params["turn"] as? [String: Any] ?? [:]
            let status = turn["status"] as? String ?? "unknown"
            if status == "completed" {
                // The last message is the answer; one before it was a preamble such as "Let me look that up."
                let messages = (turn["items"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "agentMessage" }
                return .done(messages.last?["text"] as? String ?? "")
            }
            return .failed((turn["error"] as? [String: Any])?["message"] as? String ?? "Codex stopped (\(status)).")
        case nil:
            // The answer to a request, such as thread/start with a model the plan doesn't offer.
            return ((json["error"] as? [String: Any])?["message"] as? String).map(ClaudeEvent.failed)
        default:
            // Also "error" notifications: retries, and before giving up, the reason turn/completed repeats.
            return nil
        }
    }

    /// One line of `agy --output-format stream-json`, the Antigravity CLI that Google AI plans use.
    public static func parseAntigravity(_ line: String) -> ClaudeEvent? {
        guard let json = object(line) else { return nil }
        switch json["event"] as? String {
        case "step_update":
            let step = json["step_update"] as? [String: Any] ?? [:]
            switch step["step_type"] as? String {
            case "agent_response":
                return (step["text_delta"] as? String).map(ClaudeEvent.text)
            case "tool":
                let tool = step["tool_info"] as? [String: Any] ?? [:]
                let name = (step["tool_name"] as? String ?? tool["name"] as? String ?? "").lowercased()
                let parameters = tool["parameters"] as? [String: Any] ?? [:]
                // Parameter names differ in case between tools, such as Url and query.
                func parameter(_ key: String) -> String {
                    parameters.first { $0.key.lowercased() == key }?.value as? String ?? ""
                }
                if name.contains("search_web") || name == "web_search" { return .searching(parameter("query")) }
                if name.contains("read_url") { return .reading(parameter("url")) }
                return nil
            default:
                return nil
            }
        case "result":
            let result = json["result"] as? [String: Any] ?? [:]
            let status = result["status"] as? String ?? "unknown"
            if status == "SUCCESS" { return .done(result["response"] as? String ?? "") }
            let error = result["error"] as? String ?? ""
            return .failed(error.isEmpty ? "Gemini stopped (\(status))." : error)
        default:
            return nil
        }
    }

    private static func object(_ line: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }
}
