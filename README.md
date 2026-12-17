<p align="center">
  <img src="Resources/Sprout.png" width="160" alt="Sprout app icon">
</p>

<h1 align="center">Sprout</h1>

Sprout is a Mac app for lessons and meetings. It listens, writes down what is said, and lets Claude answer questions about it. Press Quick Answer and Claude answers the question that was just asked in the room, in a few short points. You can also type your own question or attach a photo of the board or a worksheet.

![A new chat in Sprout](Screenshots/chat.png)

Chats are sorted into subjects, one per school subject for example, and each lesson gets its own chat. Answers with formulas are typeset like in a textbook. Lesson Summary in the "…" menu sums up what was covered, including homework and dates.

![Sprout's settings](Screenshots/settings.png)

## Install

You need macOS 27 or later and [Claude Code](https://code.claude.com/docs/en/overview), signed in with a Claude subscription. Sprout talks to Claude through Claude Code, so it needs no API key. To install Claude Code, run this in Terminal:

```
curl -fsSL https://claude.ai/install.sh | bash
```

Then download `Sprout.dmg` from [Releases](https://github.com/sebr1001/sprout/releases) and drag Sprout into Applications. The app isn't notarized by Apple, so macOS blocks it the first time. Open System Settings, go to Privacy & Security, and click Open Anyway next to the note about Sprout.

## Privacy

Speech is turned into text on the Mac by Apple's speech model. No audio is saved or sent anywhere. Chats, transcripts and attached files are kept in `~/Library/Application Support/Sprout`. Only when you ask for an answer does Sprout send the chat's transcript, earlier answers and attached files to Claude, under your own Claude account.

## Limits

Sprout hears what your microphone hears. In a video call with headphones, it only hears you. It understands one language at a time, which you set per subject or in Settings.

## Building from source

```
./build.sh
```

builds Sprout and puts it in `/Applications`. With `--no-install` it stays in `build/`. `swift test` runs the tests.

Formulas are drawn with a copy of [SwiftMath](https://github.com/mgriebling/SwiftMath) (MIT license) in `Sources/SwiftMath`, using the Fira Math font (SIL Open Font License).
