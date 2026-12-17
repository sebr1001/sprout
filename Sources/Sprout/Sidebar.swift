import SwiftUI
import SproutCore

/// The subjects, each a section that folds away, with their chats newest first, New Chat and their archived chats.
/// New Chat opens an empty page; the chat itself is made once Sprout listens or a question goes out.
/// Subjects keep the order they are dragged into, or show the one used last on top.
struct Sidebar: View {
    @Environment(AppModel.self) private var model
    /// Subject names, one per line, so folding survives a restart.
    @AppStorage("collapsedSubjects") private var collapsed = ""
    /// Subjects whose archive is open, one name per line.
    @AppStorage("openArchives") private var openArchives = ""
    @AppStorage("subjectSort") private var sort = SubjectSort.manual
    @State private var deleting: Subject?
    @State private var editing: Subject?
    /// The subject a dragged subject is over.
    @State private var dropTarget: Subject?

    var body: some View {
        List(selection: selection) {
            ForEach(subjects) { subject in
                Section(isExpanded: expanded(subject)) {
                    ForEach(subject.activeChats) { chat in
                        ChatRow(chat: chat).tag(chat.id as UUID?)
                    }
                    NewChatRow(subject: subject)
                    let archived = subject.archivedChats
                    if !archived.isEmpty {
                        DisclosureGroup(isExpanded: archiveOpen(subject)) {
                            ForEach(archived) { chat in
                                ChatRow(chat: chat).tag(chat.id as UUID?)
                            }
                        } label: {
                            Label("Archive", systemImage: "archivebox")
                                .foregroundStyle(.secondary)
                                .badge(archived.count)
                        }
                    }
                } header: {
                    header(subject)
                }
            }
        }
        .onDeleteCommand {
            if let chat = model.selection { Task { await model.delete(chat) } }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { model.naming = .newSubject } label: {
                    Label("New Subject", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("Add a subject, such as a school subject or a project (⇧⌘N)")
                Spacer()
                Menu {
                    Picker("Sort Subjects", selection: $sort) {
                        ForEach(SubjectSort.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Sort Subjects", systemImage: "arrow.up.arrow.down")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(sort == .manual ? "Subjects are in the order you dragged them into. Click to sort them by last use."
                      : "The subject used last is on top. Click to put them in your own order.")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        // Grey, not the app's green: New Subject, sorting and the marks here. The selected chat is grey too, through
        // the accent color that build.sh compiles.
        .tint(Palette.label)
        .toolbar {
            ToolbarItem {
                Button { model.newChat() } label: {
                    Label("New Chat", systemImage: "square.and.pencil")
                }
                .help(model.currentSubject.map { "New chat in \($0.name) (⌘N)" } ?? "New chat (⌘N)")
            }
        }
        .confirmationDialog(deleting.map { "Delete “\($0.name)”?" } ?? "", isPresented: deletingShown, presenting: deleting) { subject in
            Button("Move to Trash", role: .destructive) { Task { await model.delete(subject) } }
        } message: { subject in
            Text(subject.chats.isEmpty ? "The subject's folder goes to the Trash."
                 : "The subject and its \(subject.chats.count == 1 ? "chat go" : "\(subject.chats.count) chats go") to the Trash, with their transcripts and files.")
        }
        .sheet(item: $editing) { subject in
            SubjectSettings(subject: subject)
        }
    }

    private var subjects: [Subject] {
        switch sort {
        case .manual: model.library.subjects
        case .recent: model.library.subjects.sorted { $0.lastActivity > $1.lastActivity }
        }
    }

    /// The subject's name. In your own order it can be dragged onto another subject to take that place.
    @ViewBuilder private func header(_ subject: Subject) -> some View {
        let name = Text(subject.name)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .background {
                if dropTarget === subject {
                    RoundedRectangle(cornerRadius: 5).fill(.tint.opacity(0.25)).padding(-3)
                }
            }
            .contextMenu {
                Button("New Chat") { model.newChat(in: subject) }
                Button("Settings…") { editing = subject }
                Button("Rename…") { model.naming = .subject(subject) }
                Button("Show in Finder") { model.showInFinder(subject.folder) }
                if sort == .manual {
                    Divider()
                    Button("Move Up") { model.library.move(subject, by: -1) }
                        .disabled(model.library.subjects.first === subject)
                    Button("Move Down") { model.library.move(subject, by: 1) }
                        .disabled(model.library.subjects.last === subject)
                }
                Divider()
                Button("Delete…", role: .destructive) { deleting = subject }
            }
        if sort == .manual {
            name
                .draggable(subject.name)
                .dropDestination(for: String.self) { names, _ in
                    guard let dragged = model.library.subjects.first(where: { $0.name == names.first }) else { return false }
                    model.library.move(dragged, to: subject)
                    return true
                } isTargeted: { over in
                    if over { dropTarget = subject } else if dropTarget === subject { dropTarget = nil }
                }
        } else {
            name
        }
    }

    private var selection: Binding<UUID?> {
        Binding(get: { model.selection?.id }, set: { model.selection = model.library.chat(withID: $0) })
    }

    private var deletingShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private func expanded(_ subject: Subject) -> Binding<Bool> {
        Binding {
            !collapsed.split(separator: "\n").contains { $0 == subject.name }
        } set: { open in
            var names = collapsed.split(separator: "\n").map(String.init).filter { $0 != subject.name }
            if !open { names.append(subject.name) }
            collapsed = names.joined(separator: "\n")
        }
    }

    private func archiveOpen(_ subject: Subject) -> Binding<Bool> {
        Binding {
            openArchives.split(separator: "\n").contains { $0 == subject.name }
        } set: { open in
            var names = openArchives.split(separator: "\n").map(String.init).filter { $0 != subject.name }
            if open { names.append(subject.name) }
            openArchives = names.joined(separator: "\n")
        }
    }
}

/// How the sidebar orders the subjects.
enum SubjectSort: String, CaseIterable, Identifiable {
    case manual, recent
    var id: Self { self }
    var name: String { self == .manual ? "Your Own Order" : "Last Used First" }
}

/// A subject's own settings, from its right-click menu.
private struct SubjectSettings: View {
    let subject: Subject
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Language", selection: language) {
                        Text("As in Settings (\(model.language.name))").tag(AppModel.Language?.none)
                        ForEach(AppModel.Language.allCases) { Text($0.name).tag(Optional($0)) }
                    }
                } header: {
                    Text(subject.name)
                } footer: {
                    Text("The language people speak in this subject's lessons. Sprout listens for it in every chat of this subject.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var language: Binding<AppModel.Language?> {
        Binding(get: { subject.language }, set: { model.setLanguage($0, for: subject) })
    }
}

/// A chat in the sidebar: its title and its last question, a red waveform while the microphone writes into it,
/// and a menu behind "…" on hover.
private struct ChatRow: View {
    let chat: Chat
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.record.title).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.recording === chat {
                Image(systemName: "waveform")
                    .foregroundStyle(.red)
                    .help("Sprout is listening into this chat")
                    .accessibilityLabel("Listening")
            }
            if hovering {
                Menu { ChatMenu(chat: chat) } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Rename, archive or delete")
                .accessibilityLabel("Chat actions")
            }
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .contextMenu { ChatMenu(chat: chat) }
    }

    private var detail: String {
        if let turn = chat.record.turns.last { return turn.question ?? turn.label }
        let words = chat.transcript.wordCount
        return words > 0 ? "\(words.formatted()) words heard" : "No questions yet"
    }
}

/// New Chat at the end of a subject's chats, in grey. While its New Chat page is on screen, it is marked like a selected
/// chat.
private struct NewChatRow: View {
    let subject: Subject
    @Environment(AppModel.self) private var model

    var body: some View {
        let open = model.newChatSubject === subject
        Button { model.newChat(in: subject) } label: {
            Label("New Chat", systemImage: "plus")
                .fontWeight(open ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(open ? Palette.text : Palette.label)
        .padding(.vertical, 3)
        .background {
            if open {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Palette.text.opacity(0.12))
                    .padding(.horizontal, -8)
            }
        }
        .animation(.smooth(duration: 0.25), value: open)
        .selectionDisabled()
        .help("New chat in \(subject.name). It is saved once Sprout listens or you ask something.")
    }
}

/// What can be done with a chat, from the sidebar's right-click and "…" menus and from the toolbar.
struct ChatMenu: View {
    let chat: Chat
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Rename…", systemImage: "pencil") { model.naming = .chat(chat) }
        Button(chat.record.archived ? "Unarchive" : "Archive", systemImage: chat.record.archived ? "tray.and.arrow.up" : "archivebox") {
            model.setArchived(chat, !chat.record.archived)
        }
        Button("Show in Finder", systemImage: "folder") { model.showInFinder(chat.folder) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.delete(chat) } }
            .help("Moves the chat with its transcript and files to the Trash")
    }
}

extension ChatRecord.Turn {
    /// What the turn asked for, where it has no typed question.
    var label: String {
        switch kind {
        case .summary: "Lesson Summary"
        case .more: "More to Say"
        case nil: "Quick Answer"
        }
    }
}
