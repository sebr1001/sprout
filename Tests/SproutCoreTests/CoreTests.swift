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
