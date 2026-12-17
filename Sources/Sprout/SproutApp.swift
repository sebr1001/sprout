import AppKit
import SwiftUI

@main
struct SproutApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel

    init() {
        Library.moveOldData()
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        Window("Sprout", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 640, minHeight: 400)
                .tint(Palette.accent)
        }
        .defaultSize(width: 1000, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { model.newChat() }
                    .keyboardShortcut("n")
                Button("New Subject…") { model.naming = .newSubject }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button("Lesson Summary") { Task { await model.summarize() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!model.canSummarize)
            }
            // Here rather than on the microphone button, so ⌘R works while the transcript with the button is hidden.
            CommandMenu("Listening") {
                Button(model.listening ? "Stop Listening" : "Start Listening") { Task { await model.toggleListening() } }
                    .keyboardShortcut("r")
                    .disabled(model.starting)
            }
        }

        Settings {
            SettingsView().environment(model).tint(Palette.accent)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Without a window nobody sees that the microphone is still on.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await UpdateCheck.run() }
    }
}
