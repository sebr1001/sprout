<p align="center">
  <img src="Resources/Sprout.png" width="160" alt="Sprout app icon">
</p>

<h1 align="center">Sprout</h1>

Sprout is a Mac app for lessons and meetings. It listens, writes down what is said, and lets Claude, ChatGPT or Gemini answer questions about it. Press Quick Answer and it answers the question that was just asked in the room, in a few short points. You can also type your own question or attach a photo of the board or a worksheet.

![A new chat in Sprout](Screenshots/chat.png)

Chats are sorted into subjects, one per school subject for example, and each lesson gets its own chat. Answers with formulas are typeset like in a textbook. Lesson Summary in the "…" menu sums up what was covered, including homework and dates.

![Sprout's settings](Screenshots/settings.png)

## Install

You need macOS 27 or later and a subscription with one of the providers below. Sprout talks to the AI through the provider's command-line tool, signed in with your account, so it needs no API key and answers count against your plan. Choose the provider in Settings and click Connect: if the tool is missing, Sprout runs the maker's installer from the table first, then opens the sign-in in your browser.

| Provider | Tool | Installer |
| --- | --- | --- |
| Claude | [Claude Code](https://code.claude.com/docs/en/overview) | `curl -fsSL https://claude.ai/install.sh \| bash` |
| ChatGPT | [Codex CLI](https://developers.openai.com/codex/cli) | `curl -fsSL https://chatgpt.com/codex/install.sh \| sh` |
| Gemini | [Antigravity CLI](https://antigravity.google/product/antigravity-cli) | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` |

Google moved its Google AI plans from the Gemini CLI to the Antigravity CLI in June 2026, so Sprout uses that one. Settings lists the models your plan offers. For ChatGPT, Sprout keeps its own Codex sign-in, so you connect once in Settings even if you already use Codex.

Then download `Sprout.dmg` from [Releases](https://github.com/sebr1001/sprout/releases) and drag Sprout into Applications. The app isn't notarized by Apple, so macOS blocks it the first time. Open System Settings, go to Privacy & Security, and click Open Anyway next to the note about Sprout.

## Privacy

Speech is turned into text on the Mac by Apple's speech model. No audio is saved or sent anywhere. Chats, transcripts and settings are kept in one SQLite database, `Sprout.sqlite`, with the attached files next to it in `~/Library/Application Support/Sprout`. Only when you ask for an answer does Sprout send the chat's transcript, earlier answers and attached files to the provider chosen in Settings, under your own account.

## Limits

Sprout hears what your microphone hears. In a video call with headphones, it only hears you. It understands one language at a time, which you set per subject or in Settings.

## Building from source

```
./build.sh
```

builds Sprout and puts it in `/Applications`. With `--no-install` it stays in `build/`. `swift test` runs the tests.

Formulas are drawn with a copy of [SwiftMath](https://github.com/mgriebling/SwiftMath) (MIT license) in `Sources/SwiftMath`, using the Fira Math font (SIL Open Font License).
