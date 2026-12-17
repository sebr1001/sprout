import Foundation
import SproutCore

/// Who answers: Claude, ChatGPT or Gemini. Each through its maker's command-line tool, signed in with the person's own
/// subscription, so answers count against that plan and Sprout stores no API key.
enum Provider: String, CaseIterable, Identifiable {
    case claude, chatGPT = "chatgpt", gemini
    var id: Self { self }

    var name: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .gemini: "Gemini"
        }
    }

    /// Where Settings keeps the chosen model. Claude's key is from before there were other providers.
    var modelKey: String { self == .claude ? "model" : "\(rawValue)Model" }

    /// The command-line tool Sprout reaches the provider through.
    var tool: String {
        switch self {
        case .claude: "Claude Code"
        case .chatGPT: "the Codex CLI"
        case .gemini: "the Antigravity CLI"
        }
    }

    /// The maker's own installer, which Connect runs when the tool is missing. Each puts the tool in ~/.local/bin,
    /// where `Command.tool` looks first, and asks nothing when no terminal is attached.
    var installer: String {
        switch self {
        case .claude: "curl -fsSL https://claude.ai/install.sh | bash"
        case .chatGPT: "curl -fsSL https://chatgpt.com/codex/install.sh | sh"
        case .gemini: "curl -fsSL https://antigravity.google/cli/install.sh | bash"
        }
    }

    /// nil when the installer finished; otherwise what went wrong.
    func install() async -> String? {
        let installer = installer, tool = tool
        return await Task.detached {
            let result = Command.run("/bin/bash", ["-c", installer], timeout: 300)
            guard !result.ok else { return nil }
            let reason = result.output.split(separator: "\n").last.map { " (\($0))" } ?? ""
            return "Installing \(tool) didn't work\(reason). Check the internet connection and click Connect again, "
                + "or install it in Terminal with \(installer)"
        }.value
    }

    var notInstalled: String {
        switch self {
        case .claude: Claude.notInstalled
        case .chatGPT: Codex.notInstalled
        case .gemini: Gemini.notInstalled
        }
    }

    /// Settings' note under the provider.
    var about: String {
        switch self {
        case .claude:
            "Answers come from Claude through Claude Code, with your Claude subscription. Smaller models and less thinking answer sooner."
        case .chatGPT:
            "Answers come from ChatGPT through OpenAI's Codex CLI, with your ChatGPT plan. The models are the ones your plan offers in Codex. Sprout signs in to Codex on its own, so your Codex settings, AGENTS.md and MCP servers stay out."
        case .gemini:
            "Answers come from Gemini through Google's Antigravity CLI, with your Google account and its Google AI plan. The models are the ones your plan offers; each name includes how much it thinks."
        }
    }

    /// nil when the tool isn't installed.
    func account() async -> Account? {
        switch self {
        case .claude: await Claude.account()
        case .chatGPT: await Codex.account()
        case .gemini: await Gemini.account()
        }
    }

    /// Opens the browser to sign in and waits until that is done. Returns what went wrong, or nil.
    func signIn() async -> String? {
        switch self {
        case .claude: await Claude.signIn()
        case .chatGPT: await Codex.signIn()
        case .gemini: await Gemini.signIn()
        }
    }

    /// The models the signed-in plan offers, most capable first. Empty when the tool couldn't say.
    func models() async -> [ModelChoice] {
        switch self {
        case .claude: Claude.choices
        case .chatGPT: await Codex.models()
        case .gemini: await Gemini.models()
        }
    }

    /// The model to use when none is chosen yet, or the chosen one isn't offered anymore.
    func defaultModel(in models: [ModelChoice]) -> ModelChoice? {
        switch self {
        case .claude: models.first { $0.id == Claude.Model.opus.rawValue }
        // Gemini lists each model once per thinking level, the most thinking first; medium answers sooner.
        case .gemini: models.first { $0.id.hasSuffix("-medium") } ?? models.first
        case .chatGPT: models.first
        }
    }

    /// Sends a request made with `Prompt.request`, with the files in the order it names them. Ending the stream early,
    /// for example by cancelling the task that reads it, stops the tool.
    func answer(_ request: String, files: [URL], model: String?, effort: String?) async -> AsyncThrowingStream<ClaudeEvent, Error> {
        switch self {
        case .claude: await Claude.answer(request, files: files, model: model ?? Claude.Model.opus.rawValue, effort: effort)
        case .chatGPT: await Codex.answer(request, files: files, model: model, effort: effort)
        case .gemini: await Gemini.answer(request, files: files, model: model)
        }
    }
}

struct Account {
    var signedIn: Bool
    /// What Settings shows for the account, such as "Claude Max"; nil shows "Connected".
    var label: String?
}

extension AsyncThrowingStream where Failure == Error {
    /// A stream that fails right away, for a request that can't go out.
    static func failing(_ message: String) -> Self { Self { $0.finish(throwing: Problem(message)) } }
}
