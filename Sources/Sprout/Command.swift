import Foundation
import SproutCore

/// Runs the command-line tools that Sprout reaches the AI services through: Claude Code, Codex and the Antigravity CLI.
enum Command {
    private static var home: String { ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory() }

    /// Apps opened from the Finder don't get the shell's PATH. The tools open the browser with `open`.
    static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            + [environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        return environment
    }

    /// Finds a command-line tool: first in the usual places, then through the login shell.
    static func tool(_ name: String) -> String? {
        let places = [".local/bin", ".claude/local", ".npm-global/bin"].map { "\(home)/\($0)" } + ["/opt/homebrew/bin", "/usr/local/bin"]
        if let found = places.map({ "\($0)/\(name)" }).first(where: FileManager.default.isExecutableFile) { return found }
        let shell = run("/bin/zsh", ["-lic", "command -v \(name)"])
        return shell.output.split(separator: "\n").last.map(String.init).flatMap {
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil
        }
    }

    /// Runs a command and waits for it, at most `timeout` seconds. `variables` go into its environment.
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 30,
                    variables: [String: String] = [:]) -> (ok: Bool, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment.merging(variables) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (false, error.localizedDescription)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return (process.terminationReason == .exit && process.terminationStatus == 0, output)
    }

    /// A new empty folder for the files of one request, which `stream` removes when the command ends.
    static func scratchFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Sprout/\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Starts a command that answers a request, writes `input` to its stdin (rather than passing it as an argument, so the
    /// transcript doesn't show up in the process list) and reads what it prints, one event per line, with `parse`.
    /// `name` is how errors call the tool. Ending the stream early, for example by cancelling the task that reads it,
    /// stops the command. With `scratch`, the command runs in that folder, which is removed when it ends.
    /// Without `reply`, stdin closes after `input`. With it, stdin stays open for what `reply` makes of a line, such as
    /// the next request of a conversation, and closes once the answer is done or failed.
    static func stream(_ path: String, _ arguments: [String], input: Data, name: String, scratch: URL? = nil,
                       variables: [String: String] = [:], reply: (@Sendable (String) -> Data?)? = nil,
                       parse: @escaping @Sendable (String) -> ClaudeEvent?) -> AsyncThrowingStream<ClaudeEvent, Error> {
        AsyncThrowingStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.environment = environment.merging(variables) { $1 }
            process.currentDirectoryURL = scratch ?? FileManager.default.temporaryDirectory
            let stdin = Pipe(), output = Pipe(), errors = Pipe()
            process.standardInput = stdin
            process.standardOutput = output
            process.standardError = errors
            continuation.onTermination = { _ in if process.isRunning { process.terminate() } }
            do {
                try process.run()
            } catch {
                if let scratch { try? FileManager.default.removeItem(at: scratch) }
                return continuation.finish(throwing: error)
            }
            Task.detached {
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                if reply == nil { try? stdin.fileHandleForWriting.close() }
            }
            Task.detached {
                var ended = false
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        if let reply, let data = reply(line) { try? stdin.fileHandleForWriting.write(contentsOf: data) }
                        guard let event = parse(line) else { continue }
                        switch event {
                        case .text: break
                        case .done, .failed:
                            ended = true
                            if reply != nil { try? stdin.fileHandleForWriting.close() }
                        case .searching, .reading: ended = true
                        }
                        continuation.yield(event)
                    }
                } catch {}
                process.waitUntilExit()
                if let scratch { try? FileManager.default.removeItem(at: scratch) }
                // Usually the last line says what went wrong; this covers runs that never got that far.
                if !ended, process.terminationReason == .exit, process.terminationStatus != 0 {
                    let problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.finish(throwing: Problem("\(name) stopped: " + (problem.isEmpty ? "exit code \(process.terminationStatus)" : problem)))
                } else {
                    continuation.finish()
                }
            }
        }
    }
}
