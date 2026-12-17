import Foundation
import Observation
import SproutCore

/// The subjects and their chats, stored as plain folders in ~/Library/Application Support/Sprout: one folder per
/// subject with its settings in subject.json, in it one folder per chat with chat.json (questions and answers),
/// Transcript.txt (what was heard, as text) and Attachments (the files sent along). No audio is stored.
@MainActor @Observable
final class Library {
    static let folder = URL.applicationSupportDirectory.appending(path: "Sprout", directoryHint: .isDirectory)

    /// Sprout was called LiveAnswer until 2026-12-16: takes over its chats folder and its settings on first launch.
    static func moveOldData() {
        let old = URL.applicationSupportDirectory.appending(path: "LiveAnswer", directoryHint: .isDirectory)
        let files = FileManager.default
        if files.fileExists(atPath: old.path), !files.fileExists(atPath: folder.path) {
            try? files.moveItem(at: old, to: folder)
        }
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "tookOldSettings"), let settings = defaults.persistentDomain(forName: "local.liveanswer") {
            for (key, value) in settings where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: "tookOldSettings")
    }

    /// In the order the person dragged them into, the others after them by name.
    private(set) var subjects: [Subject] = []

    private var files: FileManager { .default }

    /// Reads every subject and chat. Returns the chat folders that couldn't be read; they stay untouched.
    func load() -> [String] {
        try? files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        var unreadable: [String] = []
        subjects = folders(in: Self.folder).map { name in
            let subject = Subject(name: name)
            if let data = try? Data(contentsOf: subject.settingsFile), let record = try? SubjectRecord.decoded(from: data) {
                subject.record = record
            }
            subject.chats = folders(in: subject.folder).compactMap { folderName in
                let folder = subject.folder.appending(path: folderName, directoryHint: .isDirectory)
                // A folder without chat.json is something else, such as one made in Finder.
                guard let data = try? Data(contentsOf: folder.appending(path: "chat.json")) else { return nil }
                guard let record = try? ChatRecord.decoded(from: data) else {
                    unreadable.append("\(name)/\(folderName)")
                    return nil
                }
                let text = (try? String(contentsOf: folder.appending(path: "Transcript.txt"), encoding: .utf8)) ?? ""
                return Chat(subject: subject, folderName: folderName, record: record,
                            transcript: Transcript(lines: Transcript.lines(fromFile: text)))
            }
            return subject
        }
        sortSubjects()
        return unreadable
    }

    func chat(withID id: UUID?) -> Chat? {
        subjects.lazy.flatMap(\.chats).first { $0.id == id }
    }

    // MARK: Subjects

    @discardableResult
    func newSubject(named name: String) throws -> Subject {
        let name = try subjectName(name, except: nil)
        let subject = Subject(name: name)
        try files.createDirectory(at: subject.folder, withIntermediateDirectories: true)
        subjects.append(subject)
        sortSubjects()
        return subject
    }

    func rename(_ subject: Subject, to name: String) throws {
        let name = try subjectName(name, except: subject)
        guard name != subject.name else { return }
        try files.moveItem(at: subject.folder, to: Self.folder.appending(path: name, directoryHint: .isDirectory))
        order = order.map { $0 == subject.name ? name : $0 }
        subject.name = name
        sortSubjects()
    }

    /// Moves the subject's folder with all its chats to the Trash, from where it can be put back.
    func delete(_ subject: Subject) throws {
        try files.trashItem(at: subject.folder, resultingItemURL: nil)
        subjects.removeAll { $0 === subject }
        order.removeAll { $0 == subject.name }
    }

    func save(_ subject: Subject) throws {
        try subject.record.encoded().write(to: subject.settingsFile, options: .atomic)
    }

    /// Puts `subject` where `target` is: after it when it came from above, before it when it came from below.
    func move(_ subject: Subject, to target: Subject) {
        guard let from = subjects.firstIndex(where: { $0 === subject }),
              let to = subjects.firstIndex(where: { $0 === target }), from != to else { return }
        var names = subjects.map(\.name)
        names.remove(at: from)
        names.insert(subject.name, at: to)
        order = names
        sortSubjects()
    }

    /// Moves the subject one place up (-1) or down (1).
    func move(_ subject: Subject, by offset: Int) {
        guard let from = subjects.firstIndex(where: { $0 === subject }), subjects.indices.contains(from + offset) else { return }
        move(subject, to: subjects[from + offset])
    }

    private func subjectName(_ typed: String, except subject: Subject?) throws -> String {
        let name = FileNames.safe(typed)
        guard !name.isEmpty else { throw Problem("A subject needs a name.") }
        let taken = subjects.filter { $0 !== subject }.map(\.name)
        guard FileNames.unique(name, taken: taken) == name else { throw Problem("There is already a subject called “\(name)”.") }
        return name
    }

    /// Subject names in the order the person dragged them into; empty until they do.
    private var order: [String] {
        get { UserDefaults.standard.stringArray(forKey: "subjectOrder") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "subjectOrder") }
    }

    private func sortSubjects() {
        let order = self.order
        subjects.sort { a, b in
            let (i, j) = (order.firstIndex(of: a.name) ?? .max, order.firstIndex(of: b.name) ?? .max)
            return i != j ? i < j : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    // MARK: Chats

    /// A new chat, titled with the date and time; its folder is named after the moment it was made.
    func newChat(in subject: Subject) throws -> Chat {
        let now = Date.now
        let folderName = FileNames.unique(Self.folderStamp.string(from: now), taken: subject.chats.map(\.folderName))
        let chat = Chat(subject: subject, folderName: folderName,
                        record: ChatRecord(title: now.formatted(.dateTime.day().month(.wide).hour().minute()), created: now),
                        transcript: Transcript())
        try files.createDirectory(at: chat.folder, withIntermediateDirectories: true)
        try save(chat)
        subject.chats.append(chat)
        return chat
    }

    func save(_ chat: Chat) throws {
        try chat.record.encoded().write(to: chat.folder.appending(path: "chat.json"), options: .atomic)
    }

    /// Moves the chat's folder to the Trash, from where it can be put back.
    func delete(_ chat: Chat) throws {
        try files.trashItem(at: chat.folder, resultingItemURL: nil)
        chat.subject.chats.removeAll { $0 === chat }
    }

    /// Adds a finished line of speech to the chat and to its Transcript.txt.
    func addLine(_ text: String, to chat: Chat) throws {
        guard let line = chat.transcript.add(text, at: .now) else { return }
        let url = chat.folder.appending(path: "Transcript.txt")
        let data = Data(Transcript.fileLine(line).utf8)
        if files.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: url)
        }
    }

    /// Copies files into the chat's Attachments folder and returns their names there.
    func attach(_ urls: [URL], to chat: Chat) throws -> [String] {
        guard !urls.isEmpty else { return [] }
        let folder = chat.attachments
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var taken = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        return try urls.map { url in
            let safe = FileNames.safe(url.lastPathComponent)
            let name = FileNames.unique(safe.isEmpty ? "File" : safe, taken: taken, isFile: true)
            try files.copyItem(at: url, to: folder.appending(path: name))
            taken.append(name)
            return name
        }
    }

    private func folders(in url: URL) -> [String] {
        let items = (try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(\.lastPathComponent)
    }

    /// Sorts by time in Finder: "2026-12-15 14.30.05".
    private static let folderStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()
}

/// A subject, such as a school subject or a project, with its chats. Its name is its folder's name.
@MainActor @Observable
final class Subject: Identifiable {
    var name: String
    var chats: [Chat] = []
    /// Its own settings, such as the language spoken in it.
    var record = SubjectRecord()

    init(name: String) { self.name = name }

    var folder: URL { Library.folder.appending(path: name, directoryHint: .isDirectory) }
    var settingsFile: URL { folder.appending(path: "subject.json") }

    /// nil for the language chosen in Settings.
    var language: AppModel.Language? { record.language.flatMap(AppModel.Language.init(rawValue:)) }

    /// Newest first: the chat used last is on top.
    var activeChats: [Chat] { chats.filter { !$0.record.archived }.sorted { $0.lastActivity > $1.lastActivity } }
    var archivedChats: [Chat] { chats.filter(\.record.archived).sorted { $0.lastActivity > $1.lastActivity } }

    /// When one of its chats was last used.
    var lastActivity: Date { chats.map(\.lastActivity).max() ?? .distantPast }
}

/// One chat, such as a lesson: its questions and answers, what was heard and the attached files.
@MainActor @Observable
final class Chat: Identifiable {
    let id = UUID()
    var subject: Subject
    let folderName: String
    var record: ChatRecord
    var transcript: Transcript
    /// Waiting for Claude, or an answer is coming in.
    var answering = false
    /// What Claude does before the answer starts, such as searching the web; nil while it thinks or writes.
    var activity: String?
    @ObservationIgnored var task: Task<Void, Never>?

    init(subject: Subject, folderName: String, record: ChatRecord, transcript: Transcript) {
        self.subject = subject
        self.folderName = folderName
        self.record = record
        self.transcript = transcript
    }

    var folder: URL { subject.folder.appending(path: folderName, directoryHint: .isDirectory) }
    var attachments: URL { folder.appending(path: "Attachments", directoryHint: .isDirectory) }
    func file(_ name: String) -> URL { attachments.appending(path: name) }

    var lastActivity: Date {
        max(record.created, record.turns.last?.asked ?? .distantPast, transcript.lines.last?.time ?? .distantPast)
    }
}
