import Foundation
import SproutCore

/// Gemini through Google's Antigravity CLI (the `agy` command), signed in with the person's Google account and its
/// Google AI plan. Google moved those plans there from the Gemini CLI in June 2026; the Gemini CLI now serves only
/// Google Cloud's Code Assist. Requests may search and read the web and read the files Sprout puts in their folder,
/// nothing else: no commands, no writing files, no browser, no MCP servers.
enum Gemini {
    static let notInstalled = """
    The Antigravity CLI isn't installed on this Mac. Sprout reaches Gemini through it, Google's tool for Google AI \
    plans. Click Connect Gemini in Settings (⌘,) to install it with Google's installer and sign in.
    """

    /// Deny rules hold in every permission mode; reading the web is allowed up front, because nobody could approve it.
    private static let permissions = #"{"permissions":{"allow":["read_url(*)"],"deny":["command(*)","write_file(*)","execute_url(*)","mcp(*)"]}}"#

    /// nil when the Antigravity CLI isn't installed.
    static func account() async -> Account? {
        await Task.detached {
            guard let agy = Command.tool("agy") else { return nil }
            return Account(signedIn: Command.run(agy, ["login", "--status"]).ok, label: "Google account")
        }.value
    }

    /// Opens the browser to sign in with a Google account and waits until that is done, at most five minutes.
    static func signIn() async -> String? {
        await Task.detached {
            guard let agy = Command.tool("agy") else { return notInstalled }
            return Command.run(agy, ["login"], timeout: 300).ok ? nil : "Signing in didn't finish. Click Connect Gemini to try again."
        }.value
    }

    /// The models of the signed-in plan, as `agy models` lists them, one entry per model and thinking level.
    static func models() async -> [ModelChoice] {
        await Task.detached {
            guard let agy = Command.tool("agy") else { return [] }
            let list = Command.run(agy, ["models"])
            return list.ok ? ModelChoice.antigravityList(list.output) : []
        }.value
    }

    static func answer(_ request: String, files: [URL], model: String?) async -> AsyncThrowingStream<ClaudeEvent, Error> {
        guard let agy = Command.tool("agy") else { return .failing(notInstalled) }
        let folder = Command.scratchFolder()
        let (images, text) = await Task.detached { Attachments.flatten(files, into: folder) }.value
        // The CLI takes only text, so the images wait in its working folder for it to open.
        let pictures = images.isEmpty ? "" : "The attached images are in your working folder: "
            + images.map(\.lastPathComponent).joined(separator: ", ") + ". Open them where they help.\n\n"
        // No way to replace the CLI's own instructions, so Sprout's come first in the message.
        let content = Claude.instructions + "\n\n---\n\n" + pictures + (text.isEmpty ? "" : text + "\n\n") + request
        let message: [String: Any] = ["event": "user", "message": ["content": content]]
        let input = (try? JSONSerialization.data(withJSONObject: message)).map { $0 + Data("\n".utf8) } ?? Data()
        var arguments = ["--input-format", "stream-json", "--output-format", "stream-json", "--disable-slash-commands",
                         "--settings", permissions]
        if let model { arguments += ["--model", model] }
        return Command.stream(agy, arguments, input: input, name: "Antigravity CLI", scratch: folder, parse: { ClaudeEvent.parseAntigravity($0) })
    }
}
