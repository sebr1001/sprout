import AppKit
import Foundation
import Observation
import SproutCore

@MainActor @Observable
final class AppModel {
    /// The language people speak. Apple's recognizer needs to know it; mixed in English words are fine.
    enum Language: String, CaseIterable, Identifiable {
        case german = "de_DE", english = "en_US"
        var id: Self { self }
        var name: String { self == .german ? "German" : "English" }
    }

    /// The key that asks for a quick answer. A bare Space is quick to reach and easy to press by accident.
    enum QuickAnswerKey: String, CaseIterable, Identifiable {
        case commandReturn, space
        var id: Self { self }
        var name: String { self == .space ? "Space" : "⌘ Return" }
        /// For sentences such as "press Quick Answer or …".
        var spoken: String { self == .space ? "the space bar" : "⌘ Return" }
    }

    /// What the name field is open for.
    enum Naming {
        case newSubject, subject(Subject), chat(Chat)
    }

    /// Most files sent with one request, the newest kept, so a long chat stays within what the models accept at once.
    static let fileLimit = 15

    let library = Library()
    /// The chat on screen. Without one, the screen shows the empty New Chat page of `newChatSubject`.
    var selection: Chat? {
        didSet {
            Self.set(selection?.id.uuidString, "selectedChat")
            // Leaving a chat, the New Chat page stays in its subject.
            if selection != nil { draftSubject = nil } else if draftSubject == nil { draftSubject = oldValue?.subject }
        }
    }
    /// The subject New Chat was last chosen in, while no chat is on screen.
    private var draftSubject: Subject?
    /// The chat the microphone writes into. It keeps listening when another chat is on screen.
    private(set) var recording: Chat?
    private(set) var listening = false
    /// Asking for the microphone or downloading the speech model.
    private(set) var starting = false
    private(set) var listeningSince: Date?
    /// nil until checked, and when the provider's command-line tool isn't installed.
    private(set) var account: Account?
    private(set) var installed = true
    private(set) var connecting = false
    /// Why connecting to the provider failed, for Settings.
    private(set) var connectionProblem: String?
    /// Something the person should know, shown above the bar until dismissed or the next action.
    var status: String?
    /// Opens the name field.
    var naming: Naming?

    /// The language of subjects that don't have their own. German whenever the Mac lists German at all: an English
    /// system often still means German conversations.
    var language = Language(rawValue: setting("language") ?? "")
        ?? (Locale.preferredLanguages.contains { $0.hasPrefix("de") } ? .german : .english) {
        didSet {
            Self.set(language.rawValue, "language")
            if listening, let chat = recording, chat.subject.language == nil { Task { await stop(); await start(in: chat) } }
        }
    }

    /// Keeps the Mac from going to sleep while Sprout listens, so a lesson without typing has no gap. The display
    /// may still turn off; closing the lid still puts the Mac to sleep.
    var keepsAwake = setting("keepsAwake") != "0" {
        didSet {
            Self.set(keepsAwake ? "1" : "0", "keepsAwake")
            updateAwake()
        }
    }

    var quickAnswerKey = QuickAnswerKey(rawValue: setting("quickAnswerShortcut") ?? "") ?? .space {
        didSet { Self.set(quickAnswerKey.rawValue, "quickAnswerShortcut") }
    }

    /// Installs new versions at launch instead of only offering their download.
    var updatesAutomatically = setting(UpdateCheck.automaticKey) != "0" {
        didSet { Self.set(updatesAutomatically ? "1" : "0", UpdateCheck.automaticKey) }
    }

    var subjectSort = SubjectSort(rawValue: setting("subjectSort") ?? "") ?? .manual {
        didSet { Self.set(subjectSort.rawValue, "subjectSort") }
    }

    /// The transcript panel next to the chat.
    var showsTranscript = setting("showsTranscript") == "1" {
        didSet { Self.set(showsTranscript ? "1" : "0", "showsTranscript") }
    }

    /// Who answers: Claude, ChatGPT or Gemini.
    var provider = Provider(rawValue: setting("provider") ?? "") ?? .claude {
        didSet {
            guard provider != oldValue else { return }
            Self.set(provider.rawValue, "provider")
            account = nil
            installed = true
            connectionProblem = nil
            models = provider == .claude ? Claude.choices : []
            modelID = Self.setting(provider.modelKey) ?? ""
            Task { await refreshAccount() }
        }
    }

    /// The models the provider offers. Claude's are fixed; ChatGPT's and Gemini's depend on the plan and come from
    /// their tools once the account is checked.
    private(set) var models: [ModelChoice] = []

    /// The chosen model, an id from `models`. Empty until there is one.
    var modelID = "" {
        didSet { if !modelID.isEmpty { Self.set(modelID, provider.modelKey) } }
    }

    /// The model asked; nil while the provider's list is unknown, so its tool picks.
    private var chosenModel: ModelChoice? {
        models.first { $0.id == modelID } ?? provider.defaultModel(in: models)
    }

    /// The thinking levels the chosen model offers; empty when its name includes one.
    var efforts: [Claude.Effort] {
        Claude.Effort.allCases.filter { chosenModel?.efforts.contains($0.rawValue) == true }
    }

    var effort = Claude.Effort(rawValue: setting("effort") ?? "") ?? .medium {
        didSet { Self.set(effort.rawValue, "effort") }
    }

    private let listener = Listener()
    /// Held while listening with `keepsAwake` on.
    @ObservationIgnored private var awake: NSObjectProtocol?

    init() {
        models = provider == .claude ? Claude.choices : []
        modelID = Self.setting(provider.modelKey) ?? ""
        do {
            try library.load()
        } catch {
            status = "Couldn't read the chats: \(error.localizedDescription)"
        }
        // A first subject, so the microphone button works right away.
        if library.subjects.isEmpty, Self.setting("madeFirstSubject") != "1" {
            _ = try? library.newSubject(named: "General")
            Self.set("1", "madeFirstSubject")
        }
        selection = library.chat(withID: Self.setting("selectedChat").flatMap(UUID.init(uuidString:)))
        listener.onStatus = { [weak self] text in self?.status = text }
    }

    private nonisolated static func setting(_ key: String) -> String? { Library.database.setting(key) }

    /// Settings are worth less than a hiccup: a value that can't be saved is just not kept.
    private static func set(_ value: String?, _ key: String) { try? Library.database.set(value, for: key) }

    // MARK: Subjects and chats

    /// Where new chats go: the subject of the chat on screen, else the subject of the New Chat page.
    var currentSubject: Subject? { selection?.subject ?? newChatSubject }

    /// The subject of the New Chat page, which shows while no chat is on screen: the one New Chat was chosen in, else
    /// the first.
    var newChatSubject: Subject? {
        guard selection == nil else { return nil }
        if let draftSubject, library.subjects.contains(where: { $0 === draftSubject }) { return draftSubject }
        return library.subjects.first
    }

    /// Shows the empty New Chat page. Nothing is saved yet: the chat is made once Sprout starts listening or a
    /// question goes out, so trying New Chat leaves no empty chats behind.
    func newChat(in subject: Subject? = nil) {
        if let subject = subject ?? currentSubject {
            draftSubject = subject
        } else {
            do {
                draftSubject = try library.newSubject(named: "General")
            } catch {
                status = "Couldn't create the subject: \(error.localizedDescription)"
            }
        }
        selection = nil
    }

    /// Makes the chat of the New Chat page and puts it on screen.
    private func makeChat() -> Chat? {
        do {
            let subject = try newChatSubject ?? library.newSubject(named: "General")
            let chat = try library.newChat(in: subject)
            selection = chat
            return chat
        } catch {
            status = "Couldn't create the chat: \(error.localizedDescription)"
            return nil
        }
    }

    /// What the name field gave for `naming`.
    func name(_ naming: Naming, _ typed: String) {
        do {
            switch naming {
            case .newSubject:
                try library.newSubject(named: typed)
            case .subject(let subject):
                try library.rename(subject, to: typed)
            case .chat(let chat):
                let title = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                chat.record.title = title
                save(chat)
            }
        } catch {
            status = error.localizedDescription
        }
    }

    /// The language Sprout listens for in the subject's chats.
    func language(for subject: Subject) -> Language { subject.language ?? language }

    /// nil: the language from Settings. Listening into this subject starts again in the new language.
    func setLanguage(_ new: Language?, for subject: Subject) {
        let before = language(for: subject)
        subject.record.language = new?.rawValue
        save(subject)
        if listening, let chat = recording, chat.subject === subject, language(for: subject) != before {
            Task { await stop(); await start(in: chat) }
        }
    }

    func setArchived(_ chat: Chat, _ archived: Bool) {
        chat.record.archived = archived
        save(chat)
    }

    /// Moves the chat to the Trash, as a folder.
    func delete(_ chat: Chat) async {
        if chat === recording { await stop() }
        chat.task?.cancel()
        do {
            try library.delete(chat)
            if selection === chat { selection = nil }
        } catch {
            status = "Couldn't delete “\(chat.record.title)”: \(error.localizedDescription)"
        }
    }

    /// Moves the subject with all its chats to the Trash, as folders.
    func delete(_ subject: Subject) async {
        if recording?.subject === subject { await stop() }
        subject.chats.forEach { $0.task?.cancel() }
        do {
            try library.delete(subject)
            if selection?.subject === subject { selection = nil }
            if draftSubject === subject { draftSubject = nil }
        } catch {
            status = "Couldn't delete “\(subject.name)”: \(error.localizedDescription)"
        }
    }

    func showInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func save(_ subject: Subject) {
        do {
            try library.save(subject)
        } catch {
            status = "Couldn't save the settings of “\(subject.name)”: \(error.localizedDescription)"
        }
    }

    private func save(_ chat: Chat) {
        do {
            try library.save(chat)
        } catch {
            status = "Couldn't save “\(chat.record.title)”: \(error.localizedDescription)"
        }
    }

    // MARK: Listening

    /// Stops listening, or starts listening into the chat on screen, a new one if there is none.
    func toggleListening() async {
        if listening { return await stop() }
        guard let chat = selection ?? makeChat() else { return }
        await start(in: chat)
    }

    /// From the New Chat page: makes the chat and listens into it, also when Sprout listens in another chat now.
    func listenInNewChat() async {
        guard !starting else { return }
        if listening { await stop() }
        guard let chat = selection ?? makeChat() else { return }
        await start(in: chat)
    }

    func start(in chat: Chat) async {
        guard !listening, !starting else { return }
        starting = true
        status = nil
        defer { starting = false }
        // Set per start: results of the final pass still arrive after Stop, and they belong to this chat.
        listener.onText = { [weak self] text in
            chat.transcript.pending = ""
            do {
                try self?.library.addLine(text, to: chat)
            } catch {
                self?.status = "Couldn't save the transcript: \(error.localizedDescription)"
            }
        }
        listener.onPending = { text in chat.transcript.pending = text }
        listener.onLive = { text in chat.transcript.live = text }
        recording = chat
        let speech = self.language(for: chat.subject)
        do {
            try await listener.start(locale: Locale(identifier: speech.rawValue), languageName: speech.name)
            listening = true
            listeningSince = .now
            status = nil
            updateAwake()
        } catch {
            await listener.stop()
            recording = nil
            status = error.localizedDescription
        }
    }

    func stop() async {
        guard listening else { return }
        listening = false
        listeningSince = nil
        updateAwake()
        await listener.stop()
        recording?.transcript.pending = ""
        recording?.transcript.live = ""
        recording = nil
    }

    private func updateAwake() {
        if listening, keepsAwake {
            if awake == nil {
                awake = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Sprout is listening")
            }
        } else if let awake {
            ProcessInfo.processInfo.endActivity(awake)
            self.awake = nil
        }
    }

    // MARK: Answers

    /// Whether Quick Answer has anything to look at in the chat on screen.
    var canQuickAnswer: Bool {
        guard let chat = selection else { return false }
        return chat === recording || !chat.transcript.lines.isEmpty
    }

    /// Answers the latest question asked in the conversation, or in the files. False when nothing was sent.
    @discardableResult
    func quickAnswer(files: [URL] = []) async -> Bool { await respond(to: nil, files: files) }

    /// Answers a typed question, with the chat as context. False when nothing was sent.
    @discardableResult
    func ask(_ question: String, files: [URL] = []) async -> Bool { await respond(to: question, files: files) }

    /// Whether the chat on screen has something to summarize.
    var canSummarize: Bool {
        guard let chat = selection else { return false }
        return chat === recording || !chat.transcript.lines.isEmpty || !chat.record.turns.isEmpty
    }

    /// Summarizes the lesson so far, from its transcript, files and answers; the summary appears in the chat.
    func summarize() async { await respond(to: nil, kind: .summary, files: []) }

    /// Whether the chat on screen has a quick answer to add points to, and isn't answering right now.
    var canAddMore: Bool {
        guard let chat = selection, !chat.answering else { return false }
        return chat.record.turns.contains { $0.isQuickAnswer && !$0.answer.isEmpty }
    }

    /// More points to say on the question of the last quick answer, ones not said yet in the chat.
    func addMore() async {
        guard canAddMore else { return }
        await respond(to: nil, kind: .more, files: [])
    }

    @discardableResult
    private func respond(to question: String?, kind: ChatRecord.Turn.Kind? = nil, files: [URL]) async -> Bool {
        guard installed else {
            status = provider.notInstalled
            return false
        }
        guard account?.signedIn != false else {
            status = "\(provider.name) isn't connected yet. Connect it in Settings (⌘,)."
            return false
        }
        // On the New Chat page, a quick answer without files has nothing to look at; the chat isn't made for it.
        if selection == nil, question == nil, kind == nil, files.isEmpty {
            status = "Nothing heard yet. Press ⌘R, or Start Listening, so Sprout can listen."
            return false
        }
        guard let chat = selection ?? makeChat() else { return false }
        // The model gets everything said up to now in the speech model's final words, never dictation's. Catching up
        // waits for them, also for words only the live line showed yet. Should they not come in time, the speech
        // model's own guess at the newest words goes along, so the question isn't missed.
        var withGuess = false
        if chat === recording {
            withGuess = !(await listener.catchUp())
        }
        let transcript = chat.transcript.text(at: .now, includingPending: withGuess)
        if question == nil, kind == nil, transcript.isEmpty, files.isEmpty {
            status = chat === recording ? "Nothing heard yet. Quick Answer works once someone has spoken."
                : recording.map { "Nothing heard in this chat. Sprout is listening in “\($0.record.title)”." }
                ?? "Nothing heard in this chat. Press ⌘R, or the microphone button under the transcript, so Sprout can listen."
            return false
        }
        let added: [String]
        do {
            added = try library.attach(files, to: chat)
        } catch {
            status = "Couldn't attach the files: \(error.localizedDescription)"
            return false
        }
        // Files taken out of the Attachments folder in Finder are left out, so the names match what is sent.
        let earlier = chat.record.turns.flatMap(\.files).filter { FileManager.default.fileExists(atPath: chat.file($0).path) }
        let sent = Array((earlier + added).suffix(Self.fileLimit))
        let now = Date.now.formatted(date: .complete, time: .shortened) + " (\(TimeZone.current.identifier))"
        let request = Prompt.request(transcript: transcript, history: chat.record.turns, files: sent, newFiles: added,
                                     question: question, kind: kind, now: now)
        chat.task?.cancel()
        chat.record.turns.append(.init(asked: .now, question: question, kind: kind, files: added))
        let turn = chat.record.turns.count - 1
        chat.answering = true
        chat.activity = nil
        status = nil
        // The question and its files are kept even if the answer fails.
        save(chat)
        let urls = sent.map(chat.file)
        let (provider, model) = (provider, chosenModel)
        // The chosen thinking level where the model offers it, else the model's own default.
        let effort = model.map { $0.efforts.contains(effort.rawValue) ? effort.rawValue : $0.defaultEffort } ?? nil
        chat.task = Task {
            do {
                for try await event in await provider.answer(request, files: urls, model: model?.id, effort: effort) {
                    // A newer question in this chat took over, or the chat was deleted.
                    if Task.isCancelled { return }
                    switch event {
                    case .text(let more):
                        chat.record.turns[turn].answer += more
                        chat.activity = nil
                    case .searching(let query):
                        // What came before the search was a preamble such as "Let me look that up."
                        chat.record.turns[turn].answer = ""
                        chat.activity = query.isEmpty ? "Searching the web …" : "Searching the web for “\(query)” …"
                    case .reading(let page):
                        chat.record.turns[turn].answer = ""
                        chat.activity = "Reading \(URL(string: page)?.host() ?? page) …"
                    case .done(let whole):
                        if !whole.isEmpty { chat.record.turns[turn].answer = whole }
                    case .failed(let problem):
                        status = problem
                    }
                }
            } catch {
                if !Task.isCancelled { status = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            chat.answering = false
            chat.activity = nil
            save(chat)
        }
        return true
    }

    // MARK: Account

    /// Checks whether the provider's tool is installed and signed in, and which models the plan offers.
    func refreshAccount() async {
        let provider = provider
        async let account = provider.account()
        async let models = provider.models()
        let (found, offered) = await (account, models)
        // Settings switched to another provider meanwhile.
        guard provider == self.provider else { return }
        installed = found != nil
        self.account = found
        if !offered.isEmpty { self.models = offered }
        if !self.models.contains(where: { $0.id == modelID }), let fallback = provider.defaultModel(in: self.models) {
            modelID = fallback.id
        }
    }

    /// Checks the sign-in of the provider's tool and, if there is none, opens the browser to sign in with the subscription.
    func connect() async {
        guard !connecting else { return }
        connecting = true
        connectionProblem = nil
        defer { connecting = false }
        let provider = provider
        await refreshAccount()
        if !installed {
            let problem = await provider.install()
            await refreshAccount()
            guard provider == self.provider else { return }
            guard installed else { return connectionProblem = problem ?? provider.notInstalled }
        }
        guard account?.signedIn != true else { return }
        let problem = await provider.signIn()
        await refreshAccount()
        guard provider == self.provider else { return }
        if account?.signedIn == true {
            // The reason Quick Answer refused is gone now.
            if status == provider.notInstalled || status?.hasSuffix("isn't connected yet. Connect it in Settings (⌘,).") == true {
                status = nil
            }
        } else {
            connectionProblem = problem ?? "Signing in didn't finish. Click Connect \(provider.name) to try again."
        }
    }
}
