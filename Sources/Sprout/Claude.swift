import Foundation
import SproutCore

/// Claude through Claude Code (the `claude` command), signed in with the user's Claude subscription. That is the
/// way a subscription reaches Claude from another app; an API key would bill separately. Requests run with web
/// search as the only tools and none of the user's Claude Code setup (CLAUDE.md, hooks, plugins, MCP servers), so
/// the chat, its attached files, the instructions below and what Claude finds online are all it sees.
enum Claude {
    /// The models Claude Code offers with a subscription, most capable first. All four were tried with a Max plan.
    enum Model: String, CaseIterable, Identifiable {
        case fable = "claude-fable-5-2", opus = "claude-opus-5-5", sonnet = "claude-sonnet-5-5", haiku = "claude-haiku-5-5"
        var id: Self { self }
        var name: String {
            switch self {
            case .fable: "Fable 5.2"
            case .opus: "Opus 5.5"
            case .sonnet: "Sonnet 5.5"
            case .haiku: "Haiku 5.5"
            }
        }
    }

    /// How much Claude thinks before answering, Claude Code's `--effort`.
    enum Effort: String, CaseIterable, Identifiable {
        case low, medium, high, xhigh, max
        var id: Self { self }
        var name: String { self == .xhigh ? "Extra high" : rawValue.capitalized }
    }

    static let instructions = """
    You help a person during a live conversation, such as a class, a meeting, an interview or a call. They keep one \
    chat per lesson or conversation. You get what their Mac's microphone picked up in this chat, transcribed by \
    speech recognition. The transcript has no speaker names and contains recognition errors. Each line starts with \
    how long ago it was said. Earlier questions and answers of the chat come along, and the person may attach \
    images or PDFs, such as a photo of the board, slides or a worksheet; use them where they help.

    There are four kinds of requests. A quick answer: find the most recent question someone asked and answer it, \
    using the whole chat as context; the newest lines usually matter most. The question can also be in newly \
    attached files. First write the question as you understood it, on one line in bold, so the person can check \
    that you picked the right one. If you find no question, say so in one sentence. A question the person typed: \
    answer it, using the transcript, the files and the earlier answers where they help. They see their question \
    above your answer, so don't repeat it. More points: the person wants to say more on the question of your most \
    recent quick answer. Give two to four further points they could say, as a short list, each one short sentence. \
    Only new points: nothing from your earlier answers, and nothing someone already said in the transcript, also \
    after your quick answer. Don't repeat the question. A lesson summary: summarize the lesson so far, so the \
    person can review it later, from the transcript, the files and the earlier answers.

    Reply in the language of the question, and always as briefly as possible: the person reads the answer at a \
    glance, often while others wait, and may say it out loud. Answer in short bullet points, as a Markdown list \
    with "- ": usually two to four, each a few words or one short line, never a paragraph. One bullet is fine when \
    the answer is a single fact. Rarely more than 50 words in all, unless the person asks for more. Give just the \
    result. Leave out steps, explanations, examples and extra facts unless the person asks for them. Where the \
    transcript lacks facts, use what you know, and say so in a few words when you are unsure. No headings or \
    tables. When the person asks for another form, such as a sentence or a text to read out, write that instead.

    A lesson summary is the exception to brevity: write it in the language the lesson was held in, as long as the \
    lesson needs, but compact. Give each topic a line in bold, with its main points as a short list below; end with \
    the tasks, homework and dates that were mentioned, if any. Leave out small talk and organizational chatter. Use \
    bold lines rather than Markdown headings, which Sprout doesn't show.

    Write formulas in LaTeX, between \\( and \\) within a sentence and between \\[ and \\] on a line of their own, \
    such as \\(v = \\frac{s}{t}\\); Sprout typesets them. Plain numbers and units stay plain text. Never use dollar \
    signs for math.

    You can search the web. Search when the answer depends on recent events, current numbers, prices, dates or \
    other facts you can't be sure of; otherwise answer right away, because every search makes the person wait. \
    One search is usually enough; open a page only when the results don't answer the question. After an answer \
    that relies on a search, add one short line with the one or two sources you used, as Markdown links.
    """

    static let notInstalled = """
    Claude Code isn't installed on this Mac. Sprout reaches Claude through it. Install it in Terminal with \
    curl -fsSL https://claude.ai/install.sh | bash and then click Connect Claude in Settings.
    """

    struct Account {
        var signedIn: Bool
        /// The subscription, such as "max" or "pro"; nil when Claude Code uses an API key.
        var plan: String?
    }

    /// nil when Claude Code isn't installed.
    static func account() async -> Account? {
        await Task.detached {
            guard let claude = tool("claude") else { return nil }
            let status = run(claude, ["auth", "status", "--json"])
            let json = (try? JSONSerialization.jsonObject(with: Data(status.output.utf8))) as? [String: Any]
            return Account(signedIn: json?["loggedIn"] as? Bool ?? false, plan: json?["subscriptionType"] as? String)
        }.value
    }

    /// Opens the browser to sign in with a Claude subscription and waits until that is done, at most five minutes.
    /// Returns what went wrong, or nil.
    static func signIn() async -> String? {
        await Task.detached {
            guard let claude = tool("claude") else { return notInstalled }
            let login = run(claude, ["auth", "login", "--claudeai"], timeout: 300)
            return login.ok ? nil : "Signing in didn't finish. Click Connect Claude to try again."
        }.value
    }

    /// Sends a request made with `Prompt.request`, with the files in the order it names them. Ending the stream early,
    /// for example by cancelling the task that reads it, stops Claude.
    static func answer(_ request: String, files: [URL], model: Model, effort: Effort) -> AsyncThrowingStream<ClaudeEvent, Error> {
        AsyncThrowingStream { continuation in
            guard let claude = tool("claude") else { return continuation.finish(throwing: Problem(notInstalled)) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: claude)
            process.arguments = ["-p", "--input-format", "stream-json", "--model", model.rawValue, "--effort", effort.rawValue, "--system-prompt", instructions,
                                 // Web search only; allowed up front, because nobody could approve it in -p mode.
                                 "--tools", "WebSearch,WebFetch", "--allowedTools", "WebSearch,WebFetch",
                                 "--safe-mode", "--strict-mcp-config", "--no-session-persistence",
                                 "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
            process.environment = environment
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            let input = Pipe(), output = Pipe(), errors = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            continuation.onTermination = { _ in if process.isRunning { process.terminate() } }
            do {
                try process.run()
            } catch {
                return continuation.finish(throwing: error)
            }
            Task.detached {
                // Through stdin rather than as an argument, so the transcript doesn't show up in the process list.
                // Files go as image and document blocks; converting a large photo takes a moment, so it happens here.
                let message = ClaudeInput.message(text: request, files: files.compactMap(Attachments.prepare))
                try? input.fileHandleForWriting.write(contentsOf: message)
                try? input.fileHandleForWriting.close()
            }
            Task.detached {
                var ended = false
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        guard let event = ClaudeEvent.parse(line) else { continue }
                        if case .text = event {} else { ended = true }
                        continuation.yield(event)
                    }
                } catch {}
                process.waitUntilExit()
                // Usually the last line says what went wrong; this covers runs that never got that far.
                if !ended, process.terminationReason == .exit, process.terminationStatus != 0 {
                    let problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.finish(throwing: Problem("Claude Code stopped: " + (problem.isEmpty ? "exit code \(process.terminationStatus)" : problem)))
                } else {
                    continuation.finish()
                }
            }
        }
    }

    // MARK: Commands

    private static var home: String { ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory() }

    /// Apps opened from the Finder don't get the shell's PATH. Claude Code opens the browser with `open`.
    private static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            + [environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        return environment
    }

    /// Finds a command-line tool: first in the usual places, then through the login shell.
    private static func tool(_ name: String) -> String? {
        let places = [".local/bin", ".claude/local", ".npm-global/bin"].map { "\(home)/\($0)" } + ["/opt/homebrew/bin", "/usr/local/bin"]
        if let found = places.map({ "\($0)/\(name)" }).first(where: FileManager.default.isExecutableFile) { return found }
        let shell = run("/bin/zsh", ["-lic", "command -v \(name)"])
        return shell.output.split(separator: "\n").last.map(String.init).flatMap {
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil
        }
    }

    /// Runs a command and waits for it, at most `timeout` seconds.
    private static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 30) -> (ok: Bool, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (false, error.localizedDescription)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return (process.terminationReason == .exit && process.terminationStatus == 0, output)
    }
}
