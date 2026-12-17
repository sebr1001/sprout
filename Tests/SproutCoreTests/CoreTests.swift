import Foundation
import Testing
@testable import SproutCore

@Test func keepsEveryLineAndSendsTheNewest() {
    let start = Date(timeIntervalSince1970: 1_000_000)
    var transcript = Transcript()
    transcript.add("Guten Morgen zusammen.", at: start)
    #expect(transcript.add("  ", at: start.addingTimeInterval(60)) == nil)
    transcript.add("Wie hoch ist\ndas Budget?", at: start.addingTimeInterval(65 * 60))
    transcript.pending = "Und wann starten wir"
    #expect(transcript.lines.map(\.text) == ["Guten Morgen zusammen.", "Wie hoch ist das Budget?"])
    #expect(transcript.wordCount == 12)
    #expect(transcript.text(at: start.addingTimeInterval(65 * 60 + 5)) == """
    [1:05:05 ago] Guten Morgen zusammen.
    [0:05 ago] Wie hoch ist das Budget?
    [0:00 ago] Und wann starten wir
    """)
    // Past the token limit the oldest lines are left out, and Claude is told so.
    #expect(transcript.text(at: start.addingTimeInterval(65 * 60 + 5), tokenLimit: 17) == """
    (Earlier lines left out.)
    [0:05 ago] Wie hoch ist das Budget?
    [0:00 ago] Und wann starten wir
    """)
}

@Test func emptyTranscriptHasNoText() {
    #expect(Transcript().text(at: .now).isEmpty)
    #expect(Transcript().wordCount == 0)
}

@Test func transcriptFileRoundTrip() {
    let time = Date(timeIntervalSince1970: 1_800_000_000)
    let line = Transcript.Line(text: "Seite 42, Aufgabe 3.", time: time)
    let file = Transcript.fileLine(line) + "a row someone typed\n" + Transcript.fileLine(.init(text: "Danke.", time: time + 61))
    #expect(Transcript.fileLine(line).hasSuffix("  Seite 42, Aufgabe 3.\n"))
    #expect(Transcript.lines(fromFile: file) == [line, .init(text: "Danke.", time: time + 61)])
    #expect(Transcript(lines: Transcript.lines(fromFile: file)).wordCount == 5)
}

@Test func chatRecordRoundTrip() throws {
    let record = ChatRecord(title: "Mathe, 15. Dezember", created: Date(timeIntervalSince1970: 1_800_000_000), turns: [
        .init(asked: Date(timeIntervalSince1970: 1_800_000_100), question: nil, files: ["Tafel.png"], answer: "**Was ist 17 · 23?**\n\n391"),
        .init(asked: Date(timeIntervalSince1970: 1_800_000_200), question: "Kürzer", answer: "391."),
    ])
    let data = try record.encoded()
    #expect(String(decoding: data, as: UTF8.self).contains("\"created\" : \"2027-01-15T08:00:00Z\""))
    #expect(try ChatRecord.decoded(from: data) == record)
    // Times from the clock have fractions of a second, which chat.json leaves out.
    let now = ChatRecord(title: "Jetzt", created: .now, turns: [.init(asked: .now, question: "Wie spät?")])
    #expect(try ChatRecord.decoded(from: now.encoded()) == now)
}

@Test func namesFinderCanShow() {
    #expect(FileNames.safe(" Mathe/Physik: 10b ") == "Mathe-Physik- 10b")
    #expect(FileNames.safe("..versteckt") == "versteckt")
    #expect(FileNames.safe(" . ") == "")
    #expect(FileNames.unique("Mathe", taken: ["Deutsch"]) == "Mathe")
    #expect(FileNames.unique("Mathe", taken: ["mathe", "Mathe 2"]) == "Mathe 3")
    #expect(FileNames.unique("Kl. 10", taken: ["Kl. 10"]) == "Kl. 10 2")
    #expect(FileNames.unique("Tafel.png", taken: ["Tafel.png"], isFile: true) == "Tafel 2.png")
}

@Test func sendsFilesBeforeTheText() throws {
    let line = ClaudeInput.message(text: "Was steht da?", files: [
        .init(mediaType: "image/png", data: Data([1, 2, 3]), name: "Tafel.png"),
        .init(mediaType: "application/pdf", data: Data([4]), name: "Blatt.pdf"),
    ])
    #expect(line.last == UInt8(ascii: "\n"))
    let json = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
    #expect(json["type"] as? String == "user")
    let message = try #require(json["message"] as? [String: Any])
    let content = try #require(message["content"] as? [[String: Any]])
    #expect(content.map { $0["type"] as? String } == ["image", "document", "text"])
    #expect((content[0]["source"] as? [String: Any])?["data"] as? String == "AQID")
    #expect((content[1]["source"] as? [String: Any])?["media_type"] as? String == "application/pdf")
    #expect(content[1]["title"] as? String == "Blatt.pdf")
    #expect(content[2]["text"] as? String == "Was steht da?")
}

@Test func readsClaudeStream() {
    #expect(ClaudeEvent.parse(#"{"type":"system","subtype":"init","model":"claude-opus-5-5"}"#) == nil)
    #expect(ClaudeEvent.parse(#"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}}"#) == nil)
    #expect(ClaudeEvent.parse(#"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Der Eiffelturm"}}}"#)
            == .text("Der Eiffelturm"))
    #expect(ClaudeEvent.parse(#"{"type":"result","subtype":"success","is_error":false,"result":"Der Eiffelturm ist 330 m hoch."}"#)
            == .done("Der Eiffelturm ist 330 m hoch."))
    // Claude Code reports a missing login as a "successful" result with is_error.
    #expect(ClaudeEvent.parse(#"{"type":"result","subtype":"success","is_error":true,"result":"Not logged in · Please run /login"}"#)
            == .failed("Not logged in · Please run /login"))
    #expect(ClaudeEvent.parse(#"{"type":"result","subtype":"error_during_execution","is_error":true}"#)
            == .failed("Claude stopped (error_during_execution)."))
    #expect(ClaudeEvent.parse("not json") == nil)
    // Tool calls come as whole assistant messages.
    #expect(ClaudeEvent.parse(#"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_01","name":"WebSearch","input":{"query":"Apple news this week December 2026","mode":"standard"},"caller":{"type":"direct"}}]}}"#)
            == .searching("Apple news this week December 2026"))
    #expect(ClaudeEvent.parse(#"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_02","name":"WebFetch","input":{"url":"https://www.apple.com/newsroom/","prompt":"Headlines"}}]}}"#)
            == .reading("https://www.apple.com/newsroom/"))
    #expect(ClaudeEvent.parse(#"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Der Eiffelturm"}]}}"#) == nil)
}

@Test func asksForTheLatestQuestionOrTheTypedOne() {
    let transcript = "[0:05 ago] Wie hoch ist das Budget?"
    #expect(Prompt.request(transcript: transcript) == """
    Transcript, oldest line first:

    [0:05 ago] Wie hoch ist das Budget?

    Quick answer: answer the most recent question asked in the conversation.
    """)
    // Earlier turns go along, so a follow-up can refer to them; an unanswered one is left out.
    let history: [ChatRecord.Turn] = [
        .init(asked: .now, question: nil, files: ["Tafel.png"], answer: "**Budget?**\n\n40.000 Euro."),
        .init(asked: .now, question: "Und der Zeitplan?"),
    ]
    #expect(Prompt.request(transcript: transcript, history: history, files: ["Tafel.png", "Plan.pdf"], newFiles: ["Plan.pdf"],
                           question: "Kürzer, bitte.") == """
    Transcript, oldest line first:

    [0:05 ago] Wie hoch ist das Budget?

    Earlier in this chat, oldest first:

    Quick answer request.
    Files: Tafel.png
    Your answer: **Budget?**

    40.000 Euro.

    Attached files, in this order: Tafel.png, Plan.pdf. New with this request: Plan.pdf

    Question from the person using Sprout: Kürzer, bitte.
    """)
    #expect(Prompt.request(transcript: "", files: ["Aufgabe.png"], newFiles: ["Aufgabe.png"],
                           now: "Tuesday, December 15, 2026 at 11:07 PM (Europe/Berlin)") == """
    It is Tuesday, December 15, 2026 at 11:07 PM (Europe/Berlin) now.

    Transcript, oldest line first:

    (Nothing heard yet.)

    Attached files, in this order: Aufgabe.png. New with this request: Aufgabe.png

    Quick answer: answer the most recent question asked in the conversation or shown in the new files.
    """)
}

@Test func leavesTheLiveGuessOutWhenAsked() {
    let start = Date(timeIntervalSince1970: 1_000_000)
    var transcript = Transcript()
    transcript.add("Was ist die Ableitung von x hoch zwei?", at: start)
    transcript.pending = "Und dann"
    #expect(transcript.text(at: start.addingTimeInterval(3), includingPending: false) == "[0:03 ago] Was ist die Ableitung von x hoch zwei?")
    #expect(transcript.text(at: start.addingTimeInterval(3)).hasSuffix("[0:00 ago] Und dann"))
}

@Test func subjectRecordRoundTrip() throws {
    let english = SubjectRecord(language: "en_US")
    #expect(try SubjectRecord.decoded(from: english.encoded()) == english)
    #expect(try SubjectRecord.decoded(from: Data("{}".utf8)) == SubjectRecord())
}

@Test func findsFormulas() {
    #expect(MathText.pieces("Keine Formel.") == [.text("Keine Formel.")])
    #expect(MathText.pieces(#"Es gilt \(v = \frac{s}{t}\), also 5 m/s."#)
        == [.text("Es gilt "), .math(#"v = \frac{s}{t}"#, display: false), .text(", also 5 m/s.")])
    #expect(MathText.pieces("**Lösung:**\n\\[ x_{1,2} = -\\frac{p}{2} \\pm \\sqrt{q} \\]\nfertig")
        == [.text("**Lösung:**\n"), .math(#"x_{1,2} = -\frac{p}{2} \pm \sqrt{q}"#, display: true), .text("\nfertig")])
    #expect(MathText.pieces("$$E = mc^2$$") == [.math("E = mc^2", display: true)])
    #expect(MathText.pieces("Mit $a^2 + b^2 = c^2$ folgt") == [.text("Mit "), .math("a^2 + b^2 = c^2", display: false), .text(" folgt")])
    // Prices are no formulas, and a formula still coming in stays text.
    #expect(MathText.pieces("between $5 and $10 a month") == [.text("between $5 and $10 a month")])
    #expect(MathText.pieces("costs $5, not \\$6") == [.text("costs $5, not \\$6")])
    #expect(MathText.pieces(#"Es gilt \(v = \frac{s}"#) == [.text(#"Es gilt \(v = \frac{s}"#)])
}

@Test func asksForASummaryOrMorePoints() throws {
    let history: [ChatRecord.Turn] = [
        .init(asked: .now, question: nil, answer: "**Was symbolisiert Moira?**\n\nDie Spaltung."),
        .init(asked: .now, question: nil, kind: .more, answer: "- Gruppenzwang"),
    ]
    let more = Prompt.request(transcript: "[0:05 ago] Moira?", history: history, kind: .more)
    #expect(more.contains("Quick answer request.\nYour answer: **Was symbolisiert Moira?**"))
    #expect(more.contains("More points request.\nYour answer: - Gruppenzwang"))
    #expect(more.hasSuffix("More points: add points the person could say on the question of your most recent quick answer, ones not said yet."))
    #expect(Prompt.request(transcript: "", history: history, kind: .summary).hasSuffix("Lesson summary: summarize this lesson so far."))
    // A typed question wins, and a turn without a kind leaves no trace in chat.json.
    #expect(Prompt.request(transcript: "", question: "Kürzer").hasSuffix("Question from the person using Sprout: Kürzer"))
    #expect(history[0].isQuickAnswer && !history[1].isQuickAnswer)
    let record = ChatRecord(title: "Englisch", created: .now, turns: history)
    #expect(try ChatRecord.decoded(from: record.encoded()) == record)
    let json = String(decoding: try record.encoded(), as: UTF8.self)
    #expect(json.components(separatedBy: "\"kind\"").count == 2)
}

@Test func readsCodexStream() {
    // Lines as `codex app-server` 0.165 printed them, shortened.
    #expect(ClaudeEvent.parseCodex(#"{"id":0,"result":{"userAgent":"sprout/0.165.0"}}"#) == nil)
    #expect(ClaudeEvent.parseCodex(#"{"method":"turn/started","params":{"threadId":"t1","turn":{"id":"u1"}}}"#) == nil)
    #expect(ClaudeEvent.parseCodex(#"{"method":"item/agentMessage/delta","params":{"threadId":"t1","turnId":"u1","itemId":"m1","delta":" Eiffelturm"}}"#)
            == .text(" Eiffelturm"))
    #expect(ClaudeEvent.parseCodex(#"{"method":"item/started","params":{"item":{"type":"webSearch","id":"w1","query":"Wetter Berlin morgen","action":{"type":"search","query":"Wetter Berlin morgen"}}}}"#)
            == .searching("Wetter Berlin morgen"))
    #expect(ClaudeEvent.parseCodex(#"{"method":"item/started","params":{"item":{"type":"webSearch","id":"w2","query":"","action":{"type":"openPage","url":"https://weather.com/"}}}}"#)
            == .reading("https://weather.com/"))
    #expect(ClaudeEvent.parseCodex(#"{"method":"turn/completed","params":{"threadId":"t1","turn":{"id":"u1","items":[{"type":"userMessage","id":"x"},{"type":"agentMessage","id":"m0","text":"Ich suche."},{"type":"agentMessage","id":"m1","text":"56","phase":"final_answer"}],"status":"completed","error":null}}}"#)
            == .done("56"))
    // Retries come as error notifications; only the failed turn counts.
    #expect(ClaudeEvent.parseCodex(#"{"method":"error","params":{"error":{"message":"Reconnecting... 2/5"},"willRetry":true,"threadId":"t1","turnId":"u1"}}"#) == nil)
    #expect(ClaudeEvent.parseCodex(#"{"method":"turn/completed","params":{"threadId":"t1","turn":{"id":"u1","items":[],"status":"failed","error":{"message":"unexpected status 401 Unauthorized"}}}}"#)
            == .failed("unexpected status 401 Unauthorized"))
    #expect(ClaudeEvent.parseCodex(#"{"id":1,"error":{"code":-32600,"message":"The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account."}}"#)
            == .failed("The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account."))
}

@Test func talksToTheCodexServer() throws {
    let start = String(decoding: CodexServer.start(model: "gpt-6-luna", instructions: "Be brief.", folder: "/tmp/x"), as: UTF8.self)
    let lines = start.split(separator: "\n").map { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    #expect(lines.map { $0?["method"] as? String } == ["initialize", "initialized", "thread/start"])
    let thread = try #require(lines[2]?["params"] as? [String: Any])
    #expect(thread["model"] as? String == "gpt-6-luna" && thread["baseInstructions"] as? String == "Be brief.")
    #expect(thread["sandbox"] as? String == "read-only" && thread["ephemeral"] as? Bool == true)

    #expect(CodexServer.threadID(in: #"{"id":1,"result":{"thread":{"id":"01a2","ephemeral":true}}}"#) == "01a2")
    #expect(CodexServer.threadID(in: #"{"id":2,"result":{"turn":{"id":"01a3"}}}"#) == nil)
    #expect(CodexServer.threadID(in: #"{"method":"thread/started","params":{"thread":{"id":"01a2"}}}"#) == nil)

    let turn = try #require(try JSONSerialization.jsonObject(with: CodexServer.turn(threadID: "01a2", text: "Was steht da?",
                                                                                      images: ["/tmp/x/Tafel.png"], effort: nil)) as? [String: Any])
    let params = try #require(turn["params"] as? [String: Any])
    #expect(params["threadId"] as? String == "01a2" && params["effort"] == nil)
    let input = try #require(params["input"] as? [[String: Any]])
    #expect(input.map { $0["type"] as? String } == ["localImage", "text"])
}

@Test func readsAntigravityStream() {
    // Lines from the Antigravity CLI's headless documentation.
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"init","conversation_id":"c3b6","init":{"cwd":"/tmp","tools":["run_command"],"permission_mode":"request-review"}}"#) == nil)
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"step_update","step_update":{"conversation_id":"9ec5","step_index":0,"state":"DONE","step_type":"user_input"}}"#) == nil)
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"step_update","step_update":{"conversation_id":"9ec5","step_index":2,"state":"ACTIVE","step_type":"agent_response","text_delta":"apple"}}"#)
            == .text("apple"))
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"step_update","step_update":{"step_index":4,"state":"DONE","step_type":"tool","tool_name":"search_web","tool_info":{"name":"search_web","parameters":{"query":"Wetter Berlin morgen"}}}}"#)
            == .searching("Wetter Berlin morgen"))
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"step_update","step_update":{"step_index":5,"state":"DONE","step_type":"tool","tool_name":"read_url_content","tool_info":{"name":"read_url_content","parameters":{"Url":"https://www.dwd.de/"}}}}"#)
            == .reading("https://www.dwd.de/"))
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"step_update","step_update":{"step_index":4,"state":"DONE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"echo hi"}}}}"#) == nil)
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"result","result":{"conversation_id":"9ec5","status":"SUCCESS","response":"apple\n","num_turns":1}}"#)
            == .done("apple\n"))
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"result","result":{"conversation_id":"","status":"ERROR","response":"","error":"invalid model selection"}}"#)
            == .failed("invalid model selection"))
    #expect(ClaudeEvent.parseAntigravity(#"{"event":"result","result":{"status":"INTERRUPTED","response":""}}"#)
            == .failed("Gemini stopped (INTERRUPTED)."))
}

@Test func listsTheModelsOfAPlan() {
    let catalog = #"{"models":[{"slug":"gpt-reserve","display_name":"GPT-Reserve","visibility":"hide","priority":1},"#
        + #"{"slug":"gpt-5.6-luna","display_name":"GPT-5.6-Luna","visibility":"list","priority":4,"default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"}]},"#
        + #"{"slug":"gpt-6-luna","display_name":"GPT-6-Luna","visibility":"list","priority":2,"default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"},{"effort":"high"}]}]}"#
    #expect(ModelChoice.codexCatalog(catalog) == [
        .init(id: "gpt-6-luna", name: "GPT-6-Luna", efforts: ["low", "medium", "high"], defaultEffort: "medium"),
        .init(id: "gpt-5.6-luna", name: "GPT-5.6-Luna", efforts: ["low", "medium"], defaultEffort: "medium"),
    ])
    #expect(ModelChoice.codexCatalog("Not logged in").isEmpty)

    // `agy models` 1.5.32 on a free account, with the note it prints on stderr.
    let free = "Fetching available models...\n" + """
    gemini-4-hydrogen-high\tGemini 4 Hydrogen (High)
    gemini-4-hydrogen-xhigh\tGemini 4 Hydrogen (XHigh)
    gemini-4-hydrogen-medium\tGemini 4 Hydrogen (Medium)
    gemini-4-hydrogen-low\tGemini 4 Hydrogen (Low)
    """
    #expect(ModelChoice.antigravityList(free).map(\.id)
            == ["gemini-4-hydrogen-low", "gemini-4-hydrogen-medium", "gemini-4-hydrogen-high", "gemini-4-hydrogen-xhigh"])

    // As Google's docs show it, with spaces.
    let list = """
    gemini-4-neon-high            Gemini 4 Neon (High)
    gemini-4-hydrogen-medium      Gemini 4 Hydrogen (Medium)
    gemini-pro-orchestrator-neon  Orchestrator (Neon)
    gemini-4-neon-low             Gemini 4 Neon (Low)
    ...
    """
    #expect(ModelChoice.antigravityList(list) == [
        .init(id: "gemini-4-neon-low", name: "Gemini 4 Neon (Low)"),
        .init(id: "gemini-4-neon-high", name: "Gemini 4 Neon (High)"),
        .init(id: "gemini-4-hydrogen-medium", name: "Gemini 4 Hydrogen (Medium)"),
    ])
}

@Test func comparesReleaseTags() {
    #expect(isNewer(tag: "v1.2.0", than: "1.1.0"))
    #expect(isNewer(tag: "v1.10.0", than: "1.9.0"))
    #expect(!isNewer(tag: "v1.1.0", than: "1.1.0"))
    #expect(!isNewer(tag: "v1.0.1", than: "1.1.0"))
}

@Test func savesChatsSubjectsAndSettings() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "Sprout.sqlite")
    var database: Database? = try Database(at: url)
    let subject = Database.SubjectRow(name: "Mathe", position: 3, language: "de_DE", collapsed: true)
    let record = ChatRecord(title: "Stunde 1", created: Date(timeIntervalSince1970: 1_800_000_000), archived: true, turns: [
        .init(asked: Date(timeIntervalSince1970: 1_800_000_100), question: nil, files: ["Tafel.png"], answer: "391"),
        .init(asked: Date(timeIntervalSince1970: 1_800_000_200), question: nil, kind: .summary),
    ])
    let chat = UUID()
    let line = Transcript.Line(text: "Seite 42.", time: Date(timeIntervalSince1970: 1_800_000_050.5))
    try database!.save(subject)
    try database!.save(record, chat: chat, subject: subject.id)
    try database!.add(line, toChat: chat)
    try database!.set("en_US", for: "language")
    // A failed change leaves nothing behind, also inside another one.
    struct Stop: Error {}
    try database!.transaction {
        try database!.set("1", for: "kept")
        #expect(throws: Stop.self) { try database!.transaction { try database!.set("1", for: "dropped"); throw Stop() } }
    }
    database = nil

    let reopened = try Database(at: url)
    #expect(try reopened.subjects() == [subject])
    let chats = try reopened.chats()
    #expect(chats.map(\.id) == [chat] && chats[0].subjectID == subject.id)
    #expect(chats[0].record == record && chats[0].lines == [line])
    #expect(reopened.setting("language") == "en_US" && reopened.setting("kept") == "1" && reopened.setting("dropped") == nil)
    #expect(try reopened.rows("PRAGMA user_version").first?[0] as? Int == Database.migrations.count)
    // Deleting the subject takes its chats, their questions and transcripts with it.
    try reopened.deleteSubject(subject.id)
    #expect(try reopened.chats().isEmpty)
    #expect(try reopened.rows("SELECT count(*) FROM turns UNION ALL SELECT count(*) FROM transcript_lines").map { $0[0] as? Int } == [0, 0])
}

@Test func importsTheFoldersOfSprout13() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? files.removeItem(at: root) }
    let old = root.appending(path: "Old"), chatFolder = old.appending(path: "P2 Englisch/2026-12-16 11.56.41")
    try files.createDirectory(at: chatFolder.appending(path: "Attachments"), withIntermediateDirectories: true)
    try files.createDirectory(at: old.appending(path: "Leer"), withIntermediateDirectories: true)
    try files.createDirectory(at: old.appending(path: "Kaputt/2026-12-16 08.00.00"), withIntermediateDirectories: true)
    try Data("nicht json".utf8).write(to: old.appending(path: "Kaputt/2026-12-16 08.00.00/chat.json"))
    try SubjectRecord(language: "en_US").encoded().write(to: old.appending(path: "P2 Englisch/subject.json"))
    let record = ChatRecord(title: "Englisch", created: Date(timeIntervalSince1970: 1_800_000_000),
                            turns: [.init(asked: Date(timeIntervalSince1970: 1_800_000_100), question: "Was?", files: ["Blatt.pdf"], answer: "Das.")])
    try record.encoded().write(to: chatFolder.appending(path: "chat.json"))
    let line = Transcript.Line(text: "Good morning.", time: Date(timeIntervalSince1970: 1_800_000_060))
    try Data(Transcript.fileLine(line).utf8).write(to: chatFolder.appending(path: "Transcript.txt"))
    try Data("%PDF".utf8).write(to: chatFolder.appending(path: "Attachments/Blatt.pdf"))
    let database = try Database(at: root.appending(path: "Sprout.sqlite"))
    let attachments = root.appending(path: "Attachments")

    let result = try FolderImport.run(from: old, into: database, attachments: attachments, defaults: [
        "subjectOrder": ["Leer", "P2 Englisch"], "collapsedSubjects": "Leer\nP2 Englisch", "openArchives": "Leer",
        "keepsAwake": NSNumber(value: false), "language": "de_DE", "selectedChat": "P2 Englisch/2026-12-16 11.56.41", "window": "x",
    ])

    #expect(result == .init(chats: 1, skipped: ["Kaputt/2026-12-16 08.00.00"]))
    let subjects = try database.subjects().sorted { $0.name < $1.name }
    #expect(subjects.map(\.name) == ["Kaputt", "Leer", "P2 Englisch"])
    #expect(subjects.map(\.position) == [nil, 0, 1] && subjects.map(\.collapsed) == [false, true, true])
    #expect(subjects.map(\.archiveOpen) == [false, true, false] && subjects[2].language == "en_US")
    let chat = try #require(try database.chats().first)
    #expect(chat.subjectID == subjects[2].id && chat.record == record && chat.lines == [line])
    #expect(files.contentsEqual(atPath: attachments.appending(path: "\(chat.id.uuidString)/Blatt.pdf").path,
                                andPath: chatFolder.appending(path: "Attachments/Blatt.pdf").path))
    #expect(database.setting("keepsAwake") == "0" && database.setting("language") == "de_DE" && database.setting("window") == nil)
    #expect(database.setting("selectedChat") == chat.id.uuidString && database.setting(FolderImport.doneKey) == "1")
    // The old folders are only read.
    #expect(files.fileExists(atPath: chatFolder.appending(path: "Attachments/Blatt.pdf").path))
}
