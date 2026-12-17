import AppKit
import Observation
import SproutCore

/// The subjects and their chats, in the database in ~/Library/Application Support/Sprout (Sprout.sqlite) with the
/// settings. Attached files are in its Attachments folder, one folder per chat. No audio is stored.
@MainActor @Observable
final class Library {
    nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "Sprout", directoryHint: .isDirectory)
    nonisolated static let attachments = folder.appending(path: "Attachments", directoryHint: .isDirectory)
    /// Where the folders of Sprout 1.3 and older go, unchanged, when they move into the database.
    nonisolated static let oldFolders = folder.appending(path: "Folders from Sprout 1.3", directoryHint: .isDirectory)

    /// Opened on first use, at launch.
    nonisolated static let database = openDatabase()

    /// Opens Sprout.sqlite. Without one, the subject folders of Sprout 1.3 and older move aside unchanged and are read
    /// into it; until that succeeds they stay there and it is tried again at the next launch. Quits when the database
    /// can't be opened, so nothing gets saved where it would be lost.
    private nonisolated static func openDatabase() -> Database {
        let files = FileManager.default
        let url = folder.appending(path: "Sprout.sqlite")
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if !files.fileExists(atPath: url.path) {
                let subjects = folders(in: folder).filter { $0 != oldFolders.lastPathComponent }
                if !subjects.isEmpty { try files.createDirectory(at: oldFolders, withIntermediateDirectories: true) }
                for name in subjects {
                    try files.moveItem(at: folder.appending(path: name), to: oldFolders.appending(path: name))
                }
            }
            let database = try Database(at: url)
            if files.fileExists(atPath: oldFolders.path), database.setting(FolderImport.doneKey) == nil {
                let defaults = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "local.sprout") ?? [:]
                let result = try FolderImport.run(from: oldFolders, into: database, attachments: attachments, defaults: defaults)
                if !result.skipped.isEmpty {
                    alert("Some chats couldn't be read",
                          "They are left as they were in “\(oldFolders.path)”: \(result.skipped.joined(separator: ", ")).")
                }
            }
            return database
        } catch {
            alert("Sprout couldn't open its chats",
                  "\(error.localizedDescription)\n\nYour chats are unchanged in “\(folder.path)”.")
            exit(1)
        }
    }

    private nonisolated static func alert(_ title: String, _ text: String) {
        MainActor.assumeIsolated {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = text
            alert.runModal()
        }
    }

    /// In the order the person dragged them into, the others after them by name.
    private(set) var subjects: [Subject] = []

    private var files: FileManager { .default }
    private var database: Database { Self.database }

    /// Reads every subject and chat.
    func load() throws {
        subjects = try database.subjects().map(Subject.init)
        let byID = Dictionary(uniqueKeysWithValues: subjects.map { ($0.id, $0) })
        for row in try database.chats() {
            guard let subject = byID[row.subjectID] else { continue }
            subject.chats.append(Chat(id: row.id, subject: subject, record: row.record, transcript: Transcript(lines: row.lines)))
        }
        sortSubjects()
    }

    func chat(withID id: UUID?) -> Chat? {
        subjects.lazy.flatMap(\.chats).first { $0.id == id }
    }

    // MARK: Subjects

    @discardableResult
    func newSubject(named name: String) throws -> Subject {
        let name = try subjectName(name, except: nil)
        let subject = Subject(Database.SubjectRow(name: name))
        try save(subject)
        subjects.append(subject)
        sortSubjects()
        return subject
    }

    func rename(_ subject: Subject, to name: String) throws {
        let name = try subjectName(name, except: subject)
        guard name != subject.name else { return }
        let old = subject.name
        subject.name = name
        do {
            try save(subject)
        } catch {
            subject.name = old
            throw error
        }
        sortSubjects()
    }

    /// Puts the subject with all its chats into the Trash as folders, from where they can still be read, and deletes it.
    func delete(_ subject: Subject) throws {
        let folder = try trashFolder().appending(path: subject.name, directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for chat in subject.chats { try write(chat, into: folder) }
        try files.trashItem(at: folder, resultingItemURL: nil)
        try database.deleteSubject(subject.id)
        for chat in subject.chats { try? files.removeItem(at: chat.attachments) }
        subjects.removeAll { $0 === subject }
    }

    func save(_ subject: Subject) throws {
        try database.save(Database.SubjectRow(id: subject.id, name: subject.name, position: subject.position,
                                              language: subject.record.language, collapsed: subject.collapsed,
                                              archiveOpen: subject.archiveOpen))
    }

    /// Puts `subject` where `target` is: after it when it came from above, before it when it came from below.
    func move(_ subject: Subject, to target: Subject) {
        guard let from = subjects.firstIndex(where: { $0 === subject }),
              let to = subjects.firstIndex(where: { $0 === target }), from != to else { return }
        var order = subjects
        order.remove(at: from)
        order.insert(subject, at: to)
        try? database.transaction {
            for (position, subject) in order.enumerated() {
                subject.position = position
                try save(subject)
            }
        }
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

    private func sortSubjects() {
        subjects.sort { a, b in
            let (i, j) = (a.position ?? .max, b.position ?? .max)
            return i != j ? i < j : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    // MARK: Chats

    /// A new chat, titled with the date and time.
    func newChat(in subject: Subject) throws -> Chat {
        let now = Date.now
        let chat = Chat(id: UUID(), subject: subject,
                        record: ChatRecord(title: now.formatted(.dateTime.day().month(.wide).hour().minute()), created: now),
                        transcript: Transcript())
        try save(chat)
        subject.chats.append(chat)
        return chat
    }

    func save(_ chat: Chat) throws {
        try database.save(chat.record, chat: chat.id, subject: chat.subject.id)
    }

    /// Puts the chat into the Trash as a folder, from where it can still be read, and deletes it.
    func delete(_ chat: Chat) throws {
        try files.trashItem(at: try write(chat, into: trashFolder()), resultingItemURL: nil)
        try database.deleteChat(chat.id)
        try? files.removeItem(at: chat.attachments)
        chat.subject.chats.removeAll { $0 === chat }
    }

    /// A new empty folder for what goes to the Trash.
    private func trashFolder() throws -> URL {
        let folder = files.temporaryDirectory.appending(path: "Sprout/\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The chat as a folder named after its title, as Sprout 1.3 kept it: chat.json, Transcript.txt and a copy of
    /// its Attachments.
    @discardableResult
    private func write(_ chat: Chat, into parent: URL) throws -> URL {
        let title = FileNames.safe(chat.record.title)
        let name = FileNames.unique(title.isEmpty ? "Chat" : title, taken: (try? files.contentsOfDirectory(atPath: parent.path)) ?? [])
        let folder = parent.appending(path: name, directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try chat.record.encoded().write(to: folder.appending(path: "chat.json"))
        try Data(chat.transcript.lines.map(Transcript.fileLine).joined().utf8).write(to: folder.appending(path: "Transcript.txt"))
        if files.fileExists(atPath: chat.attachments.path) {
            try files.copyItem(at: chat.attachments, to: folder.appending(path: "Attachments"))
        }
        return folder
    }

    /// Adds a finished line of speech to the chat and saves it.
    func addLine(_ text: String, to chat: Chat) throws {
        guard let line = chat.transcript.add(text, at: .now) else { return }
        try database.add(line, toChat: chat.id)
    }

    /// Copies files into the chat's attachments folder and returns their names there.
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

    private nonisolated static func folders(in url: URL) -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(\.lastPathComponent)
    }
}

/// A subject, such as a school subject or a project, with its chats.
@MainActor @Observable
final class Subject: Identifiable {
    let id: UUID
    var name: String
    var chats: [Chat] = []
    /// Its own settings, such as the language spoken in it.
    var record: SubjectRecord
    /// Where the person dragged it; nil until then.
    var position: Int?
    /// Folded away in the sidebar.
    var collapsed: Bool
    var archiveOpen: Bool

    init(_ row: Database.SubjectRow) {
        (id, name, record, position, collapsed, archiveOpen) =
            (row.id, row.name, SubjectRecord(language: row.language), row.position, row.collapsed, row.archiveOpen)
    }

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
    let id: UUID
    var subject: Subject
    var record: ChatRecord
    var transcript: Transcript
    /// Waiting for Claude, or an answer is coming in.
    var answering = false
    /// What Claude does before the answer starts, such as searching the web; nil while it thinks or writes.
    var activity: String?
    @ObservationIgnored var task: Task<Void, Never>?

    init(id: UUID, subject: Subject, record: ChatRecord, transcript: Transcript) {
        self.id = id
        self.subject = subject
        self.record = record
        self.transcript = transcript
    }

    /// Its attached files; the folder exists once there is one.
    var attachments: URL { Library.attachments.appending(path: id.uuidString, directoryHint: .isDirectory) }
    func file(_ name: String) -> URL { attachments.appending(path: name) }

    var lastActivity: Date {
        max(record.created, record.turns.last?.asked ?? .distantPast, transcript.lines.last?.time ?? .distantPast)
    }
}
