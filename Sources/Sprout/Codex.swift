import Foundation
import SproutCore

/// ChatGPT through OpenAI's Codex CLI (the `codex` command), signed in with the person's ChatGPT plan. Sprout gives
/// Codex its own home folder, with its own sign-in, so none of the person's Codex setup comes along: no AGENTS.md, MCP
/// servers or plugins, which would also slow every answer down. Requests run in a read-only sandbox without shell
/// commands, with live web search, through `codex app-server`, which streams the answer as it is written.
enum Codex {
    /// Codex's home folder for Sprout, hidden in Library.folder so it is never taken for a subject folder of Sprout 1.3.
    private static let home = URL.applicationSupportDirectory.appending(path: "Sprout/.codex", directoryHint: .isDirectory)
    private static var variables: [String: String] {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return ["CODEX_HOME": home.path]
    }

    static let notInstalled = """
    The Codex CLI isn't installed on this Mac. Sprout reaches ChatGPT through it. Click Connect ChatGPT in Settings (⌘,) \
    to install it with OpenAI's installer and sign in.
    """

    /// nil when Codex isn't installed.
    static func account() async -> Account? {
        await Task.detached {
            guard let codex = Command.tool("codex") else { return nil }
            // "Logged in using ChatGPT", "Logged in using an API key - sk-…" or "Not logged in".
            let status = Command.run(codex, ["login", "status"], variables: variables)
            let signedIn = status.ok && status.output.contains("Logged in")
            return Account(signedIn: signedIn, label: status.output.contains("ChatGPT") ? "ChatGPT" : "OpenAI API key")
        }.value
    }

    /// Opens the browser to sign in with ChatGPT and waits until that is done, at most five minutes.
    static func signIn() async -> String? {
        await Task.detached {
            guard let codex = Command.tool("codex") else { return notInstalled }
            return Command.run(codex, ["login"], timeout: 300, variables: variables).ok ? nil : "Signing in didn't finish. Click Connect ChatGPT to try again."
        }.value
    }

    /// The models of the signed-in plan, from Codex's model catalog, which it fetches for the account.
    static func models() async -> [ModelChoice] {
        await Task.detached {
            guard let codex = Command.tool("codex") else { return [] }
            return ModelChoice.codexCatalog(Command.run(codex, ["debug", "models"], variables: variables).output)
        }.value
    }

    static func answer(_ request: String, files: [URL], model: String?, effort: String?) async -> AsyncThrowingStream<ClaudeEvent, Error> {
        guard let codex = Command.tool("codex") else { return .failing(notInstalled) }
        let folder = Command.scratchFolder()
        let (images, text) = await Task.detached { Attachments.flatten(files, into: folder) }.value
        let arguments = ["app-server", "-c", "web_search=\"live\"",
                         "-c", "features.shell_tool=false", "-c", "features.multi_agent=false", "-c", "features.plugins=false",
                         "-c", "features.apps=false", "-c", "features.memories=false", "-c", "skills.include_instructions=false"]
        let start = CodexServer.start(model: model, instructions: Claude.instructions, folder: folder.path)
        let request = text.isEmpty ? request : text + "\n\n" + request
        return Command.stream(codex, arguments, input: start, name: "Codex", scratch: folder, variables: variables,
                              reply: { line in
                                  CodexServer.threadID(in: line).map {
                                      CodexServer.turn(threadID: $0, text: request, images: images.map(\.path), effort: effort)
                                  }
                              },
                              parse: { ClaudeEvent.parseCodex($0) })
    }
}
