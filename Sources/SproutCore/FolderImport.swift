import Foundation

/// Sprout 1.3 and older kept one folder per subject, with subject.json, and in it one folder per chat with chat.json,
/// Transcript.txt and Attachments; the settings were in UserDefaults. This reads all of that into the database once.
public enum FolderImport {
    /// The settings taken over from UserDefaults; anything else there, such as window sizes, stays there.
    static let settingKeys = ["language", "keepsAwake", "quickAnswerShortcut", "provider", "model", "chatgptModel", "geminiModel",
                              "effort", "subjectSort", "showsTranscript", "updatesAutomatically", "madeFirstSubject"]
    /// Set once the folders are in the database, so they are read only once.
    public static let doneKey = "importedFolders"

    public struct Result: Equatable, Sendable {
        public var chats = 0
        /// Chat folders whose chat.json couldn't be read, as "Subject/folder"; they stay where they are.
        public var skipped: [String] = []
    }

    /// Reads every subject and chat in `folder` and the settings in `defaults` into `database`, and copies each chat's
    /// attachments to `attachments`/<chat id>. All or nothing: when it throws, the database and `attachments` are as
    /// before. `folder` is only read.
    public static func run(from folder: URL, into database: Database, attachments: URL, defaults: [String: Any]) throws -> Result {
        let files = FileManager.default
        var result = Result()
        var copied: [URL] = []
        do {
            try database.transaction {
                let order = defaults["subjectOrder"] as? [String] ?? []
                let collapsed = names(defaults["collapsedSubjects"]), openArchives = names(defaults["openArchives"])
                // "Subject/folder", as UserDefaults remembered the chat on screen.
                var chatIDs: [String: UUID] = [:]
                for name in folders(in: folder) {
                    let subjectFolder = folder.appending(path: name, directoryHint: .isDirectory)
                    let record = (try? Data(contentsOf: subjectFolder.appending(path: "subject.json")))
                        .flatMap { try? SubjectRecord.decoded(from: $0) } ?? SubjectRecord()
                    let subject = Database.SubjectRow(name: name, position: order.firstIndex(of: name), language: record.language,
                                                      collapsed: collapsed.contains(name), archiveOpen: openArchives.contains(name))
                    try database.save(subject)
                    for chatName in folders(in: subjectFolder) {
                        let chatFolder = subjectFolder.appending(path: chatName, directoryHint: .isDirectory)
                        // A folder without chat.json is something else, such as one made in Finder.
                        guard let data = try? Data(contentsOf: chatFolder.appending(path: "chat.json")) else { continue }
                        guard let chat = try? ChatRecord.decoded(from: data) else {
                            result.skipped.append("\(name)/\(chatName)")
                            continue
                        }
                        let id = UUID()
                        try database.save(chat, chat: id, subject: subject.id)
                        let text = (try? String(contentsOf: chatFolder.appending(path: "Transcript.txt"), encoding: .utf8)) ?? ""
                        for line in Transcript.lines(fromFile: text) { try database.add(line, toChat: id) }
                        let old = chatFolder.appending(path: "Attachments", directoryHint: .isDirectory)
                        if files.fileExists(atPath: old.path) {
                            try files.createDirectory(at: attachments, withIntermediateDirectories: true)
                            let new = attachments.appending(path: id.uuidString, directoryHint: .isDirectory)
                            try files.copyItem(at: old, to: new)
                            copied.append(new)
                        }
                        chatIDs["\(name)/\(chatName)"] = id
                        result.chats += 1
                    }
                }
                for key in settingKeys {
                    switch defaults[key] {
                    case let text as String: try database.set(text, for: key)
                    case let flag as Bool: try database.set(flag ? "1" : "0", for: key)
                    default: break
                    }
                }
                if let path = defaults["selectedChat"] as? String, let id = chatIDs[path] {
                    try database.set(id.uuidString, for: "selectedChat")
                }
                try database.set("1", for: doneKey)
            }
        } catch {
            for url in copied { try? files.removeItem(at: url) }
            throw error
        }
        return result
    }

    /// Names kept one per line.
    private static func names(_ value: Any?) -> Set<String> {
        Set((value as? String ?? "").split(separator: "\n").map(String.init))
    }

    private static func folders(in url: URL) -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(\.lastPathComponent)
    }
}
