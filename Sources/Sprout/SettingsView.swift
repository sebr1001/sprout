import SwiftUI

/// Settings (⌘,): the language people speak, the Quick Answer key, who answers and how, and where the chats are.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(UpdateCheck.automaticKey) private var updatesAutomatically = true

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
                Picker("Provider", selection: $model.provider) {
                    ForEach(Provider.allCases) { Text($0.name).tag($0) }
                }
                LabeledContent("Account") { account }
                if !model.models.isEmpty {
                    Picker("Model", selection: $model.modelID) {
                        ForEach(model.models) { Text($0.name).tag($0.id) }
                    }
                }
                if !model.efforts.isEmpty {
                    Picker("Thinking", selection: $model.effort) {
                        ForEach(model.efforts) { Text($0.name).tag($0) }
                    }
                }
            } header: {
                Text("Answers")
            } footer: {
                Text(model.connectionProblem ?? (model.installed ? model.provider.about : model.provider.notInstalled))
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

            Section {
                Toggle("Update automatically", isOn: $updatesAutomatically)
            } header: {
                Text("Updates")
            } footer: {
                Text(updatesAutomatically
                     ? "When Sprout starts, it looks for a newer version on GitHub, installs it and asks whether to restart."
                     : "When Sprout starts, it looks for a newer version on GitHub and offers to download it.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .task { await model.refreshAccount() }
    }

    @ViewBuilder private var account: some View {
        if model.connecting {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(model.installed ? "Waiting for the sign-in in your browser …" : "Installing \(model.provider.tool) …")
            }
        } else if let account = model.account, account.signedIn {
            Text(account.label ?? "Connected")
        } else if model.account == nil, model.installed {
            ProgressView().controlSize(.small)
        } else {
            Button("Connect \(model.provider.name)") { Task { await model.connect() } }
                .help(model.installed ? "Sign in to your \(model.provider.name) account in the browser"
                      : "Install \(model.provider.tool), then sign in to your \(model.provider.name) account in the browser")
        }
    }
}
