import Foundation
import SQLite3

/// Everything Sprout keeps, in one SQLite file: subjects, chats with their questions, answers and transcripts, and the
/// settings. Attached files stay files, one folder per chat, named by the chat's id.
public final class Database: @unchecked Sendable {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
    }

    /// The schema, one step per version. `PRAGMA user_version` counts the steps a file has had. Never change a step
    /// that shipped; add a new one at the end.
    static let migrations = [
        """
        CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE subjects (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL UNIQUE COLLATE NOCASE,
            position INTEGER,
            language TEXT,
            collapsed INTEGER NOT NULL DEFAULT 0,
            archive_open INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE chats (
            id TEXT PRIMARY KEY,
            subject_id TEXT NOT NULL REFERENCES subjects(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            created REAL NOT NULL,
            archived INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE turns (
            chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
            position INTEGER NOT NULL,
            asked REAL NOT NULL,
            question TEXT,
            kind TEXT,
            files TEXT NOT NULL DEFAULT '[]',
            answer TEXT NOT NULL DEFAULT '',
            PRIMARY KEY (chat_id, position)
        );
        CREATE TABLE transcript_lines (
            chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
            time REAL NOT NULL,
            text TEXT NOT NULL
        );
        CREATE INDEX transcript_lines_by_chat ON transcript_lines (chat_id);
        """,
    ]

    private var handle: OpaquePointer?

    public init(at url: URL) throws {
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let failure = failure()
            sqlite3_close(handle)
            throw failure
        }
        try execute("PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL")
        let version = try rows("PRAGMA user_version").first?[0] as? Int ?? 0
        guard version <= Self.migrations.count else {
            throw Failure(errorDescription: "The chats were saved by a newer version of Sprout. Install the newest version.")
        }
        for (step, sql) in Self.migrations.enumerated().dropFirst(version) {
            try transaction { try execute(sql + "\nPRAGMA user_version = \(step + 1);") }
        }
    }

    deinit { sqlite3_close(handle) }

    // MARK: SQL

    /// Runs `body` so that all of its changes are saved, or none when it throws. Can be nested.
    @discardableResult
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("SAVEPOINT change")
        do {
            let value = try body()
            try execute("RELEASE change")
            return value
        } catch {
            try? execute("ROLLBACK TO change; RELEASE change")
            throw error
        }
    }

    /// Statements without values, separated by semicolons.
    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    /// Runs one statement with `values` for its question marks: String, Int, Bool, Double, Date, UUID or nil. Columns
    /// come back as String, Int, Double or nil.
    @discardableResult
    func rows(_ sql: String, _ values: [Any?] = []) throws -> [[Any?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case nil: sqlite3_bind_null(statement, index)
            case let text as String: sqlite3_bind_text(statement, index, text, -1, transient)
            case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
            case let flag as Bool: sqlite3_bind_int64(statement, index, flag ? 1 : 0)
            case let number as Double: sqlite3_bind_double(statement, index, number)
            case let date as Date: sqlite3_bind_double(statement, index, date.timeIntervalSince1970)
            case let id as UUID: sqlite3_bind_text(statement, index, id.uuidString, -1, transient)
            case let other?: preconditionFailure("Can't store \(type(of: other))")
            }
        }
        var result: [[Any?]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(statement)).map { column -> Any? in
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER: Int(sqlite3_column_int64(statement, column))
                    case SQLITE_FLOAT: sqlite3_column_double(statement, column)
                    case SQLITE_TEXT: String(cString: sqlite3_column_text(statement, column))
                    default: nil
                    }
                })
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    private func failure() -> Failure {
        Failure(errorDescription: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite couldn't open the file.")
    }

    // MARK: Settings

    public func setting(_ key: String) -> String? {
        (try? rows("SELECT value FROM settings WHERE key = ?", [key]))?.first?[0] as? String
    }

    /// nil removes the setting, so the default applies again.
    public func set(_ value: String?, for key: String) throws {
        if let value {
            try rows("INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value", [key, value])
        } else {
            try rows("DELETE FROM settings WHERE key = ?", [key])
        }
    }

    // MARK: Subjects

    public struct SubjectRow: Equatable, Sendable {
        public var id: UUID
        public var name: String
        /// Where the person dragged it; nil for subjects never moved, which come after, by name.
        public var position: Int?
        /// A locale such as "en_US"; nil for the language chosen in Settings.
        public var language: String?
        /// Folded away in the sidebar.
        public var collapsed: Bool
        public var archiveOpen: Bool

        public init(id: UUID = UUID(), name: String, position: Int? = nil, language: String? = nil, collapsed: Bool = false,
                    archiveOpen: Bool = false) {
            (self.id, self.name, self.position, self.language, self.collapsed, self.archiveOpen) =
                (id, name, position, language, collapsed, archiveOpen)
        }
    }

    public func subjects() throws -> [SubjectRow] {
        try rows("SELECT id, name, position, language, collapsed, archive_open FROM subjects").map { row in
            SubjectRow(id: UUID(uuidString: row[0] as! String)!, name: row[1] as! String, position: row[2] as? Int,
                       language: row[3] as? String, collapsed: row[4] as? Int == 1, archiveOpen: row[5] as? Int == 1)
        }
    }

    public func save(_ subject: SubjectRow) throws {
        try rows("""
            INSERT INTO subjects (id, name, position, language, collapsed, archive_open) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT (id) DO UPDATE SET name = excluded.name, position = excluded.position, language = excluded.language,
                collapsed = excluded.collapsed, archive_open = excluded.archive_open
            """, [subject.id, subject.name, subject.position, subject.language, subject.collapsed, subject.archiveOpen])
    }

    /// Deletes the subject with all its chats.
    public func deleteSubject(_ id: UUID) throws {
        try rows("DELETE FROM subjects WHERE id = ?", [id])
    }

    // MARK: Chats

    public struct ChatRow: Sendable {
        public var id: UUID
        public var subjectID: UUID
        public var record: ChatRecord
        public var lines: [Transcript.Line]
    }

    /// Every chat with its questions, answers and transcript.
    public func chats() throws -> [ChatRow] {
        var turns: [String: [ChatRecord.Turn]] = [:]
        for row in try rows("SELECT chat_id, asked, question, kind, files, answer FROM turns ORDER BY chat_id, position") {
            let files = try JSONDecoder().decode([String].self, from: Data((row[4] as! String).utf8))
            turns[row[0] as! String, default: []].append(.init(
                asked: Self.date(row[1]), question: row[2] as? String, kind: (row[3] as? String).flatMap(ChatRecord.Turn.Kind.init),
                files: files, answer: row[5] as! String))
        }
        var lines: [String: [Transcript.Line]] = [:]
        for row in try rows("SELECT chat_id, time, text FROM transcript_lines ORDER BY rowid") {
            lines[row[0] as! String, default: []].append(.init(text: row[2] as! String, time: Self.date(row[1])))
        }
        return try rows("SELECT id, subject_id, title, created, archived FROM chats").map { row in
            let id = row[0] as! String
            return ChatRow(id: UUID(uuidString: id)!, subjectID: UUID(uuidString: row[1] as! String)!,
                           record: ChatRecord(title: row[2] as! String, created: Self.date(row[3]), archived: row[4] as? Int == 1,
                                              turns: turns[id] ?? []),
                           lines: lines[id] ?? [])
        }
    }

    /// Saves the chat's title, archive state, subject and all its questions and answers; the transcript is saved line
    /// by line with `add`.
    public func save(_ record: ChatRecord, chat id: UUID, subject: UUID) throws {
        try transaction {
            try rows("""
                INSERT INTO chats (id, subject_id, title, created, archived) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET subject_id = excluded.subject_id, title = excluded.title,
                    created = excluded.created, archived = excluded.archived
                """, [id, subject, record.title, record.created, record.archived])
            try rows("DELETE FROM turns WHERE chat_id = ?", [id])
            for (position, turn) in record.turns.enumerated() {
                let files = String(decoding: try JSONEncoder().encode(turn.files), as: UTF8.self)
                try rows("INSERT INTO turns (chat_id, position, asked, question, kind, files, answer) VALUES (?, ?, ?, ?, ?, ?, ?)",
                         [id, position, turn.asked, turn.question, turn.kind?.rawValue, files, turn.answer])
            }
        }
    }

    public func add(_ line: Transcript.Line, toChat id: UUID) throws {
        try rows("INSERT INTO transcript_lines (chat_id, time, text) VALUES (?, ?, ?)", [id, line.time, line.text])
    }

    /// Deletes the chat with its questions, answers and transcript.
    public func deleteChat(_ id: UUID) throws {
        try rows("DELETE FROM chats WHERE id = ?", [id])
    }

    private static func date(_ value: Any?) -> Date {
        Date(timeIntervalSince1970: value as? Double ?? Double(value as? Int ?? 0))
    }
}
