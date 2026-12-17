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

    /// How much the model thinks before answering: `--effort` in Claude Code, `model_reasoning_effort` in Codex.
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
    Claude Code isn't installed on this Mac. Sprout reaches Claude through it. Click Connect Claude in Settings (⌘,) \
    to install it with Anthropic's installer and sign in.
    """

    /// Settings' model list.
    static let choices = Model.allCases.map { ModelChoice(id: $0.rawValue, name: $0.name, efforts: Effort.allCases.map(\.rawValue)) }

    /// nil when Claude Code isn't installed.
    static func account() async -> Account? {
        await Task.detached {
            guard let claude = Command.tool("claude") else { return nil }
            let status = Command.run(claude, ["auth", "status", "--json"])
            let json = (try? JSONSerialization.jsonObject(with: Data(status.output.utf8))) as? [String: Any]
            // The subscription, such as "max" or "pro"; none when Claude Code uses an API key.
            let plan = json?["subscriptionType"] as? String
            return Account(signedIn: json?["loggedIn"] as? Bool ?? false, label: plan.map { "Claude \($0.capitalized)" })
        }.value
    }

    /// Opens the browser to sign in with a Claude subscription and waits until that is done, at most five minutes.
    /// Returns what went wrong, or nil.
    static func signIn() async -> String? {
        await Task.detached {
            guard let claude = Command.tool("claude") else { return notInstalled }
            let login = Command.run(claude, ["auth", "login", "--claudeai"], timeout: 300)
            return login.ok ? nil : "Signing in didn't finish. Click Connect Claude to try again."
        }.value
    }

    /// Sends a request made with `Prompt.request`, with the files in the order it names them.
    static func answer(_ request: String, files: [URL], model: String, effort: String?) async -> AsyncThrowingStream<ClaudeEvent, Error> {
        guard let claude = Command.tool("claude") else { return .failing(notInstalled) }
        // Files go as image and document blocks; converting a large photo takes a moment, so it happens off the main thread.
        let message = await Task.detached { ClaudeInput.message(text: request, files: files.compactMap(Attachments.prepare)) }.value
        let arguments = ["-p", "--input-format", "stream-json", "--model", model, "--system-prompt", instructions,
                         // Web search only; allowed up front, because nobody could approve it in -p mode.
                         "--tools", "WebSearch,WebFetch", "--allowedTools", "WebSearch,WebFetch",
                         "--safe-mode", "--strict-mcp-config", "--no-session-persistence",
                         "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
            + (effort.map { ["--effort", $0] } ?? [])
        return Command.stream(claude, arguments, input: message, name: "Claude Code", parse: { ClaudeEvent.parse($0) })
    }
}
