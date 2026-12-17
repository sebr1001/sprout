# Sprout

A Mac app for lessons and meetings. It listens, writes down what is said, and has Claude answer questions about it: the question that was asked last when you press Quick Answer, or one you type. Speech is turned into text on the Mac while you listen; only that text and the files you attach go to Claude, and only when you ask for an answer.

## Using it

The sidebar holds your subjects, such as one per school subject, and each subject holds its chats, one per lesson or meeting, the most recent first. Click a subject's name to fold its chats away. New Subject at the bottom of the sidebar (⇧⌘N) adds a subject; New Chat below a subject's chats opens an empty New Chat page for that subject, and the pencil at the top (⌘N) one for the subject of the chat on screen. The chat itself is only made, and saved, once Sprout starts listening (Start Listening on the page, the microphone button or ⌘R) or you send a question, so trying New Chat leaves no empty chats behind. While the page is open, its New Chat row in the sidebar is highlighted. Right-click a chat, or point at it and click "…", to rename, archive or delete it. Archived chats move to the Archive at the end of their subject, which opens with a click and shows how many chats it holds; Delete moves a chat to the Trash. Right-click a subject's name to change its settings, rename it, show its folder, move it up or down, or delete it.

Drag a subject's name onto another subject to put it in that place. The arrows next to New Subject switch between that order and Last Used First, which puts the subject used last on top.

A subject's Settings hold the language people speak in its lessons, such as English for an English class. Sprout listens for that language in every chat of the subject; "As in Settings" uses the language from Settings.

The microphone button sits at the bottom right of Transcript, the panel that the button at the top right opens. It (or ⌘R, also with the panel hidden) turns on the microphone and writes what it hears into the chat on screen, or into a new chat when the New Chat page is open. The first time, macOS asks whether Sprout may use the microphone. While listening, the button shows a stop symbol and how long Sprout has been listening; clicking it stops. Hiding the panel hides the button, and Sprout keeps listening. You can open other chats meanwhile; the one being written to shows a red waveform in the sidebar.

The chat on screen keeps one question with its answer in focus, centered on the screen, and opens on the newest. The questions above and below stay in view, blurred and greyed, and come into focus as they reach the middle. Scrolling settles on the nearest one with a soft spring, and every scroll moves at least one question. A new question glides into the middle. An answer taller than the screen is read by scrolling through it. A click on a blurred question brings it to the middle; away from the newest, Latest Answer above the bar brings it back. Below floats a bar:

- Quick Answer on the right (Space) has Claude find the most recent question in the chat and answer it. The answer appears as it is written: the question in bold first, then the answer in a few short bullet points you can take in at a glance. Answers to typed questions come as short bullet points too, unless you ask for another form, such as a sentence. In Settings, ⌘Return can be the Quick Answer key instead.
- More to Say, the small button right of Quick Answer, continues the last quick answer: Claude adds two to four further points you could say on its question, ones not in its earlier answers and not said yet in the lesson. It works once the chat has a quick answer.
- The field in the middle takes your own question. Return or the arrow sends it. Claude answers it with the chat as context, its earlier questions and answers included, so a follow-up such as "shorter, please" works. With Space as the Quick Answer key, Space in the empty field still means Quick Answer; once you type, it is a space.
- The paperclip in the field attaches images and PDFs, such as a photo of the board, slides or a worksheet. You can also drop them on the window or paste them with ⌘V, screenshots included. They go to Claude with the next question, and Claude keeps seeing them for the rest of the chat. Click a file in the chat to open it.
- When an answer needs current facts, such as news, prices or dates, Claude searches the web first. The chat shows what it searches for, and the answer ends with the sources as links. A search makes the answer take longer: in tests, 13 to 16 seconds instead of 5 to 7.

Lesson Summary in the "…" menu at the top right (⇧⌘S) summarizes the lesson so far from its transcript, files and answers: each topic with its main points, then homework, tasks and dates that were mentioned. The summary appears in the chat like an answer, so you can ask follow-ups about it.

Formulas in answers, as in maths or physics, are typeset: fractions, roots, powers and Greek letters look as in a textbook.

Transcript at the top right shows what was heard in the chat, line by line with the time. While Sprout listens into the chat, what is being said right now grows at the bottom like any other line, so you can see that it hears. That line comes from Apple's dictation model, which writes words the moment they are said, and is only for the screen: as soon as the speech model has finished a line, that line takes the words' place, and only the speech model's lines go to Claude. At its bottom, left of the microphone button, it shows whether Sprout is listening, with a pulsing red dot, and how many words were heard in the chat. That area keeps the same height whatever it shows, and opening the panel or changing its width keeps the newest line in view. The window's title shows the subject and the chat. Messages that need attention appear above the bar.

The gear at the top right (⌘,) opens Settings:

- Language: German or English, the language people speak, for subjects without a language of their own. The transcriber works in one language at a time, so English speech with German selected gives poor text. Changing it while listening restarts the microphone. If the speech model for a language isn't on the Mac yet, Sprout downloads it first.
- Keep the Mac awake while listening: on by default. The Mac doesn't go to sleep on its own during a lesson without typing; the display may still turn off, and closing the lid still puts it to sleep.
- Quick Answer key: Space, which is quickest but easy to press by accident, or ⌘Return.
- Account: Sprout talks to Claude through Claude Code, so it uses whatever account Claude Code is signed in with, and shows the plan, such as "Claude Max". If Claude Code isn't signed in, Connect Claude opens the Claude sign-in page in the browser.
- Model and Thinking: which Claude answers (Fable 5.2, Opus 5.5, Sonnet 5.5 or Haiku 5.5) and how much it thinks first (Low to Max). Opus 5.5 at Medium is the default. Smaller models and less thinking answer sooner.
- Chats: the folder where the chats are kept, with a button that shows it in Finder.

## Where chats are kept

Everything stays on your Mac in `~/Library/Application Support/Sprout`: one folder per subject, and in it one folder per chat, named after the date and time the chat was started.

```
Sprout/
  Mathe/
    subject.json        the subject's settings, such as its language
    2026-12-15 08.00.12/
      chat.json         title, questions and answers
      Transcript.txt    what was heard, one line each with date and time
      Attachments/      the attached files
```

Renaming a subject renames its folder. A chat's title is kept in `chat.json`, so renaming a chat leaves its folder name as it is. Deleting a chat or a subject moves its folder to the Trash.

## How it works

Transcription uses Apple's on-device speech model (`SpeechTranscriber` in the Speech framework, macOS 26 and later), fed straight from the microphone. The same audio goes to Apple's dictation model (`DictationTranscriber`) for the live line in the transcript only. On an M3 Pro it transcribes a minute of German in about 1.2 seconds. Transcribing 20 minutes of recorded audio after the fact would take about 17 seconds, so Sprout transcribes continuously while it listens and keeps no audio. Each finished line goes into the chat's `Transcript.txt` right away. When you ask for an answer, Sprout first has the speech model finish everything heard up to that moment and waits for those final words, also for words only the live line showed yet, so the question you just heard is included in the speech model's text. Only if that takes longer than 4 seconds does the speech model's own first guess at the newest words go along instead; the dictation model's text never goes to Claude.

A request carries the chat's transcript, up to the newest 100,000 tokens (about ten hours of talking), each line with its age like `[3:12 ago] …`, which lets Claude tell the latest question from older background. The chat's last 50 questions and answers go along, and so do its 15 newest attached files; images larger than 2000 pixels are scaled down first. The request runs `claude -p` (Claude Code's non-interactive mode) with the model and thinking level from Settings (`--model claude-opus-5-5 --effort medium` by default), the message and its files as JSON on standard input (`--input-format stream-json`), with web search as its only tools (`--tools WebSearch,WebFetch`, allowed up front because nobody could approve them in this mode), without saving a session, and with `--safe-mode`, so none of your Claude Code customizations (CLAUDE.md, skills, plugins, hooks, MCP servers) are loaded. The instructions for Claude are in `Sources/Sprout/Claude.swift`; they ask for formulas in LaTeX, which Sprout typesets with [SwiftMath](https://github.com/mgriebling/SwiftMath) (MIT license), copied into `Sources/SwiftMath` with its Fira Math font in `Resources/MathFonts`. In a test with a short meeting transcript, Opus 5.5 at medium started answering after about a second and was done after about seven. With a photo of a board and a two-page worksheet attached, it was done after about six.

## Privacy

Audio stays in memory on the Mac and is never written to disk or sent anywhere. Transcripts, questions, answers and attached files are saved in the folder above, on your Mac only. Quick Answer and typed questions send the chat's transcript, its earlier questions and answers and its attached files to Anthropic through Claude Code, under your Claude account. When Claude searches the web, its search queries, which can contain words from the conversation, go through Anthropic's web search, and pages it opens are fetched from their websites.

## Limits

- Sprout hears what the microphone hears. In a video call with headphones it hears you, not the other people.
- One language at a time.
- A long chat sends only its newest 100,000 tokens of transcript, its last 50 questions and answers and its 15 newest files. The budget leaves room in a 200,000-token context for the files and the answer.

## Requirements

macOS 27 or later and [Claude Code](https://code.claude.com/docs/en/overview), signed in with a Claude subscription. Install Claude Code in Terminal with `curl -fsSL https://claude.ai/install.sh | bash`.

## Building

```
./build.sh
```

builds the app, signs it with the Apple Development certificate (so macOS remembers the microphone permission across builds) and puts it in `/Applications`. `./build.sh --no-install` leaves it in `build/`. `swift test` checks the transcript and its file format, `chat.json` and `subject.json`, the names of folders and files, what is sent to Claude, how Claude Code's output is read and how formulas are found in answers.

The app icon is `Resources/Sprout.icns`. Its green is Sprout's accent color: the main buttons are the icon's mint with its dark green on them, and links, marks and controls in the chat are green too. The sidebar stays grey: the selected chat, New Chat, New Subject and sorting. For what macOS draws itself, such as the selected chat, `build.sh` compiles a grey accent color from `Resources/Assets.xcassets` with `actool`, which comes with Xcode; without Xcode those keep the system's accent color. The drafts it was picked from are in `Entwürfe Icon/`.
