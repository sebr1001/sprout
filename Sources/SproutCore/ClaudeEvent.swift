import Foundation

/// One line of `claude -p --output-format stream-json --include-partial-messages`, as far as Sprout cares.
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
        guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return nil }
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
}
