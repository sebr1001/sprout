import SwiftUI

/// Settings (⌘,): the language people speak, the Quick Answer key, how Claude answers, and where the chats are.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Language", selection: $model.language) {
                    ForEach(AppModel.Language.allCases) { Text($0.name).tag($0) }
                }
                Toggle("Keep the Mac awake while listening", isOn: $model.keepsAwake)
            } header: {
                Text("Listening")
            } footer: {
                Text("Sprout transcribes on this Mac, in the language people speak. Speech in another language comes out garbled. A subject can have its own language: right-click its name in the sidebar and choose Settings. While Sprout listens, the Mac doesn't go to sleep on its own; the display may turn off, and closing the lid still puts it to sleep.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Key", selection: $model.quickAnswerKey) {
                    ForEach(AppModel.QuickAnswerKey.allCases) { Text($0.name).tag($0) }
                }
            } header: {
                Text("Quick Answer")
            } footer: {
                Text("Space is quickest, but easy to press by accident. It asks only while the question field is empty.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Account") { account }
                Picker("Model", selection: $model.claudeModel) {
                    ForEach(Claude.Model.allCases) { Text($0.name).tag($0) }
                }
                Picker("Thinking", selection: $model.effort) {
                    ForEach(Claude.Effort.allCases) { Text($0.name).tag($0) }
                }
            } header: {
                Text("Claude")
            } footer: {
                Text(model.connectionProblem ?? (model.claudeInstalled
                    ? "Answers come from Claude through Claude Code, with your Claude subscription. Smaller models and less thinking answer sooner."
                    : Claude.notInstalled))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Section {
                LabeledContent("Folder") {
                    Text(Library.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Button("Show in Finder") { model.showInFinder(Library.folder) }
            } header: {
                Text("Chats")
            } footer: {
                Text("One folder per subject, and in it one per chat: the questions and answers, what was heard as text, and the attached files. No audio is kept.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .task { await model.refreshClaude() }
    }

    @ViewBuilder private var account: some View {
        if model.connecting {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Waiting for the sign-in in your browser …")
            }
        } else if let account = model.account, account.signedIn {
            Text(account.plan.map { "Claude \($0.capitalized)" } ?? "Connected")
        } else if model.account == nil, model.claudeInstalled {
            ProgressView().controlSize(.small)
        } else {
            Button("Connect Claude") { Task { await model.connectClaude() } }
                .help("Sign in with your Claude subscription in the browser")
        }
    }
}
