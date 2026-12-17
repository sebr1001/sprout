import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers
import SproutCore

/// The chat on screen: its questions and answers, the one in focus centered with the others blurred above and below, opening on the newest, under a title with the subject
/// and the chat. Without a chat, the empty New Chat page. Below floats a Liquid Glass bar with a
/// field for typed questions with a paperclip, Quick Answer and More, which adds points to the last quick answer. The toolbar's "…" menu has the lesson summary. Images and PDFs can also be dropped on the
/// window or pasted. What was heard shows in the inspector on the right, with the microphone button at its bottom.
struct ChatScreen: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    /// Attached, not sent yet.
    @State private var files: [URL] = []
    @State private var importing = false
    @State private var dropping = false
    @AppStorage("showsTranscript") private var showsTranscript = false
    @FocusState private var typing: Bool

    var body: some View {
        page
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Palette.background)
            .overlay {
                if dropping {
                    RoundedRectangle(cornerRadius: 18).strokeBorder(.tint, lineWidth: 3).padding(10).allowsHitTesting(false)
                }
            }
            .safeAreaBar(edge: .bottom) { bar }
            .navigationTitle(title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        if let chat = model.selection {
                            // Its ⇧⌘S is in the menu bar, so it works without opening this menu.
                            Button("Lesson Summary", systemImage: "list.bullet.clipboard") { Task { await model.summarize() } }
                                .disabled(!model.canSummarize)
                                .help("Summarize this lesson: topics, main points, homework and dates. It appears in the chat (⇧⌘S)")
                            Divider()
                            ChatMenu(chat: chat)
                        }
                    } label: {
                        Label("Chat", systemImage: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .disabled(model.selection == nil)
                    .help("Lesson summary, rename, archive or delete this chat")
                    Button { showsTranscript.toggle() } label: {
                        Label("Transcript", systemImage: "text.quote")
                    }
                    .help(showsTranscript ? "Hide the transcript" : "Show what was heard in this chat")
                    SettingsLink { Label("Settings", systemImage: "gearshape") }
                        .help("Settings: language, account, model and thinking (⌘,)")
                }
            }
            .inspector(isPresented: $showsTranscript) {
                TranscriptPanel(chat: model.selection)
                    .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
            }
            .onDrop(of: [.fileURL, .image], isTargeted: $dropping, perform: drop)
            .fileImporter(isPresented: $importing, allowedContentTypes: Attachments.types, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { add(urls) }
            }
            .background(PasteCatcher { add($0) })
    }

    // MARK: Page

    private var title: String {
        if let chat = model.selection { return "\(chat.subject.name) – \(chat.record.title)" }
        return model.newChatSubject.map { "\($0.name) – New Chat" } ?? "Sprout"
    }

    @ViewBuilder private var page: some View {
        if let chat = model.selection {
            if chat.record.turns.isEmpty {
                hint(model.recording === chat
                     ? "Sprout is listening. When someone asks a question, press Quick Answer or \(model.quickAnswerKey.spoken), or type your own question below."
                     : "Press ⌘R, or the microphone button at the bottom of Transcript on the right, and Sprout listens and writes down what is said, into this chat. When someone asks a question, press Quick Answer, or type your own question below. Images and PDFs can come along: use the paperclip, drop them here or paste them.")
            } else {
                TurnList(chat: chat).id(chat.id)
            }
        } else if let subject = model.newChatSubject {
            NewChatPage(subject: subject).id(ObjectIdentifier(subject))
        } else {
            VStack(alignment: .leading, spacing: 18) {
                Text("Subjects keep chats together: one subject per school subject or project, one chat per lesson or meeting.")
                    .foregroundStyle(Palette.label)
                Button("New Subject…") { model.naming = .newSubject }
            }
            .modifier(Column())
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).foregroundStyle(Palette.label).modifier(Column())
    }

    // MARK: Bar

    private var bar: some View {
        VStack(spacing: 10) {
            if let status = model.status { note(status) }
            if !files.isEmpty { attached }
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 12) {
                    questionField
                    quickAnswerButton
                    moreButton
                }
            }
        }
        .font(.system(size: 14))
        .frame(maxWidth: 680)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private var questionField: some View {
        HStack(spacing: 4) {
            Button { importing = true } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 30, height: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.label)
            .help("Attach images or PDFs. You can also drop them on the window or paste them.")
            .accessibilityLabel("Attach files")
            TextField("Ask a question", text: $draft)
                .textFieldStyle(.plain)
                .focused($typing)
                .onSubmit(send)
                // With Space as the Quick Answer key, Space in the empty field asks for a quick answer, as anywhere
                // else in the window.
                .onKeyPress(.space) {
                    guard draft.isEmpty, model.quickAnswerKey == .space else { return .ignored }
                    if canQuickAnswer { quickAnswer() }
                    return .handled
                }
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(canSend ? Palette.ink : .white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(canSend ? Palette.mint : Color.gray.opacity(0.4)))
                    .animation(.smooth(duration: 0.2), value: canSend)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("Send the question to \(model.provider.name) (Return)")
            .accessibilityLabel("Send question")
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
        .frame(height: barHeight)
        .glassEffect(.regular, in: .capsule)
    }

    private var quickAnswerButton: some View {
        Button(action: quickAnswer) {
            Text("Quick Answer").padding(.horizontal, 18)
        }
        .buttonStyle(.green)
        .keyboardShortcut(quickAnswerShortcut)
        .disabled(!canQuickAnswer)
        .help("\(model.provider.name) answers the latest question asked in this chat (\(model.quickAnswerKey.name))")
    }

    /// Continues the last quick answer with points not said yet.
    private var moreButton: some View {
        Button { Task { await model.addMore() } } label: {
            Image(systemName: "text.badge.plus")
        }
        .buttonStyle(.green)
        .disabled(!model.canAddMore)
        .help("More to say: further points for the last Quick Answer, ones nobody has said yet")
        .accessibilityLabel("More to say")
    }

    private var quickAnswerShortcut: KeyboardShortcut? {
        switch model.quickAnswerKey {
        case .commandReturn: KeyboardShortcut(.return, modifiers: .command)
        // Space types into a field that already has text; otherwise it asks for a quick answer.
        case .space: draft.isEmpty ? KeyboardShortcut(.space, modifiers: []) : nil
        }
    }

    /// Files waiting to go with the next question, each with a button to take it off again.
    private var attached: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(files, id: \.self) { url in
                    HStack(spacing: 8) {
                        Thumbnail(url: url, side: 28)
                        Text(url.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 170, alignment: .leading)
                        Button { files.removeAll { $0 == url } } label: {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.label)
                        .help("Don't send this file")
                        .accessibilityLabel("Remove \(url.lastPathComponent)")
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 12)
                    .padding(.vertical, 6)
                    .background(Palette.text.opacity(0.07), in: .rect(cornerRadius: 12))
                }
            }
            .padding(8)
        }
        .scrollIndicators(.never)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty }
    private var canQuickAnswer: Bool { model.canQuickAnswer || !files.isEmpty }

    private func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return quickAnswer() }
        let sending = files
        draft = ""
        files = []
        Task {
            // Kept for another try when nothing was sent, such as before Claude is connected.
            if !(await model.ask(question, files: sending)) {
                if draft.isEmpty { draft = question }
                add(sending)
            }
        }
    }

    private func quickAnswer() {
        let sending = files
        files = []
        Task { if !(await model.quickAnswer(files: sending)) { add(sending) } }
    }

    private func add(_ urls: [URL]) {
        files += urls.filter { !files.contains($0) }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, Attachments.isSupported(url) else { return }
                    Task { @MainActor in add([url]) }
                }
            } else {
                // A picture without a file, such as one dragged out of a web page.
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let url = Attachments.save(imageData: data) else { return }
                    Task { @MainActor in add([url]) }
                }
            }
        }
        return true
    }

    private func note(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(text)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.status = nil } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.label)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

/// The questions and answers of a chat. The one in focus sits in the middle of the visible area, sharp and untouched;
/// the ones above and below stay in view, blurred and greyed. Scrolling snaps the nearest one into the middle as the
/// swipe slows down. An answer taller than the view is read by scrolling through it, and comes to rest with its start
/// or end at the edge of the visible area, never under the toolbar or the bar. A click on a blurred one brings it to
/// the middle; Latest Answer brings back the newest.
///
/// Everything is measured on screen, in window coordinates: the middle of the visible area (an overlay, which stays
/// clear of the toolbar and the bar) and each question's position. How the snapping's numbers relate to the scroll
/// offset is learned from where a snap actually comes to rest, so a different inset can't put it off.
private struct TurnList: View {
    let chat: Chat
    @State private var position = ScrollPosition(idType: Int.self)
    /// The question in the middle.
    @State private var focused: Int
    /// Each question's frame in the stack.
    @State private var frames: [Int: CGRect] = [:]
    /// The visible area between the toolbar and the bar, in window coordinates.
    @State private var area: CGRect = .zero
    @State private var scrolling = false
    @State private var opened = false
    /// Changes with every scrolled point; not observed, so scrolling doesn't redraw the list.
    @State private var tracker = Tracker()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let stack = "turns"

    init(chat: Chat) {
        self.chat = chat
        _focused = State(initialValue: max(chat.record.turns.count - 1, 0))
    }

    private var newest: Int { chat.record.turns.count - 1 }

    /// The frames in order; empty until every question is measured.
    private var ordered: [CGRect] {
        let all = (0...max(newest, 0)).compactMap { frames[$0] }
        return all.count == newest + 1 ? all : []
    }

    var body: some View {
        let turns = chat.record.turns
        // Room above the first question and below the last, so they too can sit in the middle.
        let room = max(area.height / 2 - 48, 0)
        ScrollView {
            VStack(spacing: 48) {
                Color.clear.frame(height: room)
                ForEach(turns.indices, id: \.self) { index in
                    item(index, turns[index])
                }
                Color.clear.frame(height: room)
            }
            .coordinateSpace(.named(Self.stack))
            .scrollTargetLayout()
        }
        .scrollPosition($position)
        .scrollIndicators(.never)
        .scrollTargetBehavior(CenterSnap(frames: ordered, visible: area.height, tracker: tracker))
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
            tracker.offset = offset
        }
        .onScrollPhaseChange { _, phase in
            scrolling = phase != .idle
            switch phase {
            case .tracking, .interacting:
                // The user scrolls: the snapping is theirs again, and what it sent before no longer counts.
                tracker.auto = false
                tracker.sent = nil
                tracker.goal = nil
            case .idle:
                settle()
            default:
                break
            }
        }
        .overlay {
            Color.clear
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0 }
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            ZStack { if focused < newest { latestButton } }
                .animation(.smooth(duration: 0.3), value: focused < newest)
        }
        .onChange(of: turns.count) { old, new in
            if new > old { show(new - 1) }
        }
        // Opens on the newest, once everything is measured.
        .onChange(of: ordered.count) {
            if !opened, !ordered.isEmpty, area.height > 0 {
                opened = true
                show(focused, animated: false)
            }
        }
        // The newest answer grows as it comes in: keep it in the middle until it is taller than the view, then leave
        // it alone, so it can be read while it is written. Without animation the correction lands in the same frame
        // as the growth; an animated one showed it pushed down first and pulled it back up, with every line.
        .onChange(of: frames[newest]?.height ?? 0) {
            guard focused == newest, !scrolling, opened, (frames[newest]?.height ?? 0) <= area.height else { return }
            scroll(to: newest, anchor: .center, animation: nil)
        }
        // A resized window or a taller bar moves the middle: measure it again once the layout has settled.
        .onChange(of: area) {
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                if !scrolling { measure() }
            }
        }
    }

    private func item(_ index: Int, _ turn: ChatRecord.Turn) -> some View {
        let middle = area.midY, visible = area.height, still = reduceMotion
        return TurnView(chat: chat, turn: turn, live: chat.answering && index == newest)
            .modifier(Column())
            .id(index)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.stack)) } action: { frames[index] = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY } action: { tracker.middles[index] = $0 }
            // Sharp in the middle; blurred, greyed and a little smaller further away. Only the position decides, so
            // it changes as smoothly as the scrolling, with no step when the scrolling stops. Near the middle it is
            // exactly untouched, so the text in focus stays crisp.
            .visualEffect { view, proxy in
                let frame = proxy.frame(in: .global)
                // How far the middle of the view is from the question's own middle part: just its middle for a short
                // one, most of it for a long one, so a long answer stays sharp wherever it is read, also near its end.
                let reach = min(frame.height / 2, visible * 0.3)
                let away = max(0, frame.minY + reach - middle, middle - (frame.maxY - reach))
                // Eases in and out: flat in the middle and far away, so nothing jumps at either end.
                let t = min(max((away - 36) / max(visible * 0.3, 1), 0), 1)
                let focus = 1 - t * t * (3 - 2 * t)
                let soft = focus < 1 && !still
                return view
                    .opacity(0.3 + 0.7 * focus)
                    .blur(radius: soft ? (1 - focus) * 5 : 0)
                    .scaleEffect(soft ? 0.96 + 0.04 * focus : 1)
            }
            .simultaneousGesture(TapGesture().onEnded {
                if index != focused { show(index, down: index > focused) }
            })
    }

    /// How far a question is from sitting in the middle, measured on screen.
    private func distance(_ index: Int) -> CGFloat {
        guard let middle = tracker.middles[index], let frame = frames[index] else { return .infinity }
        // As in the blur: the distance to the question's middle part, which for a long one is most of it.
        let reach = min(frame.height / 2, area.height * 0.3)
        return max(0, abs(middle - area.midY) - (frame.height / 2 - reach))
    }

    private func focusNearest() {
        guard newest >= 0 else { return }
        focused = (0...newest).min { distance($0) < distance($1) } ?? focused
    }

    /// The scrolling came to rest.
    private func settle() {
        let sent = tracker.sent, goal = tracker.goal, goalIndex = tracker.goalIndex
        tracker.sent = nil
        tracker.goal = nil
        tracker.goalIndex = nil
        tracker.auto = false
        // It rests where the snapping sent it, so this says how the snapping's numbers relate to the scroll offset:
        // they differ by an inset, and which one depends on the system. Learned rather than assumed.
        if let sent {
            let seen = sent - tracker.offset
            if abs(seen) < 150 { tracker.fix = seen }
        }
        measure()
        focusNearest()
        // Only before that was learned can a snap miss its place; then it moves there now, once.
        if let goal, let index = goalIndex, let rested = tracker.restedAt, abs(rested - goal) > 3, let frame = frames[index] {
            let half = area.height / 2
            let atStart = frame.height <= area.height || abs(goal - (frame.minY + half)) < abs(goal - (frame.maxY - half))
            show(index, down: atStart)
        }
    }

    /// Where the middle of the visible area is in the stack, from a question's place in the stack and on screen.
    private func measure() {
        guard area.height > 0 else { return }
        let index = tracker.middles[focused] != nil ? focused : (tracker.middles.keys.first ?? focused)
        guard let middle = tracker.middles[index], let frame = frames[index] else { return }
        let rested = frame.midY + (area.midY - middle)
        tracker.restedAt = rested
        tracker.shift = rested - (tracker.offset + tracker.fix)
    }

    /// Scrolls the question into the middle; one taller than the view shows its start, or its end coming from below.
    private func show(_ index: Int, down: Bool = true, animated: Bool = true) {
        guard index >= 0 else { return }
        let tall = (frames[index]?.height ?? 0) > area.height
        focused = index
        scroll(to: index, anchor: tall ? (down ? .top : .bottom) : .center,
               animation: animated && !reduceMotion ? .spring(response: 0.5, dampingFraction: 0.86) : nil)
    }

    /// Scrolls there itself; the snapping leaves that scroll alone.
    private func scroll(to index: Int, anchor: UnitPoint, animation: Animation?) {
        tracker.auto = true
        tracker.sent = nil
        tracker.goal = nil
        tracker.goalIndex = nil
        withAnimation(animation) { position.scrollTo(id: index, anchor: anchor) }
        Task {
            try? await Task.sleep(for: .seconds(animation == nil ? 0.1 : 0.7))
            if !scrolling {
                tracker.auto = false
                measure()
            }
        }
    }

    private var latestButton: some View {
        Button { show(newest) } label: {
            Label("Latest Answer", systemImage: "arrow.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.bottom, 14)
        .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottom)))
        .help("Back to the newest answer")
    }
}

/// What the list and its snapping share while scrolling, without redrawing anything.
private final class Tracker {
    /// The scroll offset plus the top inset.
    var offset: CGFloat = 0
    /// Each question's middle, in window coordinates.
    var middles: [Int: CGFloat] = [:]
    /// The middle of the visible area in the stack is a scroll target's top plus this; nil until measured.
    var shift: CGFloat?
    /// The middle of the visible area in the stack where the scrolling last came to rest.
    var restedAt: CGFloat?
    /// A scroll target's top minus `offset` once there, as learned from the last snap.
    var fix: CGFloat = 0
    /// The scroll target's top the snapping last chose, and the middle it meant to bring the question there to.
    var sent: CGFloat?
    var goal: CGFloat?
    var goalIndex: Int?
    /// The list is scrolling itself, to show a question.
    var auto = false
}

/// Snaps the scrolling so that it comes to rest with one question exactly in the middle, as the swipe slows down. The
/// swipe's own momentum decides how far it goes: a flick glides over several questions, a short swipe moves one, and
/// even a small one of 40 points moves on to the next. Inside a question taller than the view it scrolls freely and
/// stops where the swipe ends; past its start or end it rests on that edge, and 40 points past it moves on to the
/// next. Does nothing until the middle is measured, or while the list scrolls itself.
private struct CenterSnap: ScrollTargetBehavior {
    /// The questions' frames in the stack, in order.
    var frames: [CGRect]
    var visible: CGFloat
    let tracker: Tracker

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard !tracker.auto, let shift = tracker.shift, visible > 0, !frames.isEmpty else { return }
        let half = visible / 2
        let proposed = target.rect.minY + shift
        let start = tracker.restedAt ?? proposed
        /// Where the middle rests on a question: its middle, or for a tall one the point nearest to `middle` that
        /// keeps it filling the view.
        func rest(_ index: Int, near middle: CGFloat) -> CGFloat {
            let frame = frames[index]
            return frame.height <= visible ? frame.midY : min(max(middle, frame.minY + half), frame.maxY - half)
        }
        func nearest(_ middle: CGFloat) -> Int {
            frames.indices.min { abs(rest($0, near: middle) - middle) < abs(rest($1, near: middle) - middle) } ?? 0
        }
        let from = nearest(start)
        let left = rest(from, near: proposed)
        var to = nearest(proposed)
        // Even a short swipe moves on: 40 points away from where it would rest on the question it started on.
        if to == from, abs(proposed - left) > 40 { to = from + (proposed > left ? 1 : -1) }
        to = min(max(to, 0), frames.count - 1)
        let goal = rest(to, near: proposed)
        if abs(goal - proposed) < 0.5 {
            // Reading inside a long one: it stops where the swipe ends.
            tracker.goal = nil
            tracker.goalIndex = nil
        } else {
            target.rect.origin.y = goal - shift
            tracker.goal = goal
            tracker.goalIndex = to
        }
        tracker.sent = target.rect.minY
    }
}

/// The empty page New Chat opens. The chat is made, and saved, once Sprout starts listening or a question goes out.
private struct NewChatPage: View {
    let subject: Subject
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 8) {
                Text(subject.name.uppercased())
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Palette.label)
                Text("New Chat")
                    .font(.custom("Avenir Next", size: 34).weight(.semibold))
                    .foregroundStyle(Palette.text)
            }
            Text(explanation)
                .font(.custom("Avenir Next", size: 17))
                .lineSpacing(3)
                .foregroundStyle(Palette.label)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            Button { Task { await model.listenInNewChat() } } label: {
                HStack(spacing: 8) {
                    if model.starting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "mic.fill")
                    }
                    Text(model.listening ? "Listen Here Instead" : "Start Listening")
                }
                .padding(.horizontal, 22)
            }
            .buttonStyle(GlassPill(tint: .red))
            .font(.system(size: 15))
            .disabled(model.starting)
            .help(model.recording.map { "Stop listening in “\($0.record.title)” and listen into a new chat in \(subject.name)" }
                  ?? "Start a chat in \(subject.name) and listen into it (⌘R)")
        }
        .padding(40)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 14)
        .onAppear { withAnimation(.smooth(duration: 0.45)) { shown = true } }
    }

    private var explanation: String {
        if let other = model.recording {
            return "Sprout is listening in “\(other.record.title)”. Listen here instead, or ask a question below."
        }
        return "Start listening, or ask a question below. The chat is saved as soon as it begins."
    }
}

/// One question with its answer. A quick answer starts with the question the model found, in bold.
private struct TurnView: View {
    let chat: Chat
    let turn: ChatRecord.Turn
    /// The answer is still coming in.
    let live: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let question = turn.question {
                Text(question).bold().foregroundStyle(Palette.text).textSelection(.enabled)
            } else {
                Text(turn.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.label)
            }
            if !turn.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(turn.files, id: \.self) { name in FileChip(url: chat.file(name)) }
                    }
                }
                .scrollIndicators(.never)
            }
            if !turn.answer.isEmpty {
                AnswerText(markdown: turn.answer).foregroundStyle(Palette.text).textSelection(.enabled)
            } else if live {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(chat.activity ?? "Thinking …").foregroundStyle(Palette.label)
                }
            } else {
                Text("No answer.").foregroundStyle(Palette.label)
            }
        }
    }
}

/// An attached file in the chat; a click opens it, for example in Preview.
private struct FileChip: View {
    let url: URL

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 8) {
                Thumbnail(url: url, side: 36)
                Text(url.lastPathComponent)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 200, alignment: .leading)
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .background(Palette.text.opacity(0.07), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.text)
        .help("Open \(url.lastPathComponent)")
    }
}

/// A small picture of a file: the image itself, the first page of a PDF, or the file's icon until that is ready.
struct Thumbnail: View {
    let url: URL
    let side: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(true)
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 2,
                                                           representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
    }
}

/// What was heard in the chat, line by line with the time. While Sprout listens into the chat, what is being said
/// right now grows at the bottom like any other line, written by Apple's dictation model as it hears it. That line is
/// for the screen only: once the speech model has finished a line, its words take their place, and those are what
/// Claude gets. At the bottom, whether Sprout listens, how many words were heard and the microphone button; hiding the
/// panel hides them, and listening goes on.
private struct TranscriptPanel: View {
    let chat: Chat?

    var body: some View {
        Group {
            if let chat, !chat.transcript.lines.isEmpty || !chat.transcript.live.isEmpty {
                TranscriptLines(chat: chat).id(chat.id)
            } else {
                Text(chat == nil ? "Start listening, and what is said shows up here as text. No audio is kept."
                     : "What Sprout hears in this chat shows up here, as text. No audio is kept.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(16)
            }
        }
        // Always the same height, so the lines above never shift when its text changes.
        .safeAreaBar(edge: .bottom, spacing: 0) { ListeningBar(chat: chat) }
    }
}

/// The transcript's lines, the newest at the bottom. It follows new lines unless scrolled up to read. Opening the panel
/// or changing its width keeps the newest line in view, instead of leaving the lines somewhere in between.
private struct TranscriptLines: View {
    let chat: Chat
    @State private var position = ScrollPosition(edge: .bottom)
    /// At the newest line: what the person last scrolled to, not what layout did on its own.
    @State private var following = true

    var body: some View {
        let lines = chat.transcript.lines
        ScrollView {
            // Not lazy: a lazy stack guesses the height of lines it hasn't drawn, and the view then lands between lines.
            VStack(alignment: .leading, spacing: 10) {
                ForEach(lines.indices, id: \.self) { index in
                    TranscriptRow(time: lines[index].time, text: lines[index].text)
                }
                if !chat.transcript.live.isEmpty {
                    TranscriptRow(time: .now, text: chat.transcript.live)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .onScrollPhaseChange { old, new, context in
            guard new == .idle, old != .idle else { return }
            let geometry = context.geometry
            following = geometry.visibleRect.maxY - geometry.contentInsets.bottom >= geometry.contentSize.height - 24
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
            if following { position.scrollTo(edge: .bottom) }
        }
        .onAppear { position.scrollTo(edge: .bottom) }
    }
}

private struct TranscriptRow: View, Equatable {
    let time: Date
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(time, format: .dateTime.hour().minute())
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(text)
        }
    }
}

/// The bottom of Transcript: whether Sprout listens and how much it heard on the left, the microphone button on the
/// right. Its height stays the same whatever it shows.
private struct ListeningBar: View {
    let chat: Chat?
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let words = chat?.transcript.wordCount ?? 0
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if listeningHere {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(.red)
                            .symbolEffect(.pulse, isActive: !reduceMotion)
                            .accessibilityHidden(true)
                    }
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                }
                if let detail = detail(words) {
                    Text(detail)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduceMotion ? nil : .snappy, value: words)
            RecordButton().fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(height: 76)
    }

    private var listeningHere: Bool { model.listening && chat != nil && model.recording === chat }

    private var title: String {
        if model.starting { return "Starting …" }
        if listeningHere { return "Listening" }
        if let other = model.recording { return "Listening in “\(other.record.title)”" }
        return "Not listening"
    }

    private func detail(_ words: Int) -> String? {
        let heard = "\(words.formatted()) \(words == 1 ? "word" : "words") heard"
        if model.starting { return nil }
        if listeningHere { return words > 0 ? heard : "Nothing heard yet" }
        if model.recording != nil { return words > 0 ? heard + " here" : nil }
        return words > 0 ? heard : "⌘R or the microphone starts it"
    }
}

/// A red microphone to start; while listening, a stop button that shows for how long. ⌘R does the same from the
/// menu, also while the transcript is hidden.
private struct RecordButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            Task { await model.toggleListening() }
        } label: {
            if let since = model.listeningSince {
                HStack(spacing: 7) {
                    Image(systemName: "stop.fill").foregroundStyle(.red)
                    Text(since, style: .timer).monospacedDigit()
                }
                .padding(.horizontal, 16)
                .fixedSize()
            } else if model.starting {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "mic.fill")
            }
        }
        .buttonStyle(GlassPill(tint: model.listening || model.starting ? nil : .red))
        .font(.system(size: 14))
        .disabled(model.starting)
        .help(help)
        .accessibilityLabel(model.listening ? "Stop listening" : model.starting ? "Starting" : "Start listening")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.listening)
    }

    private var help: String {
        if let chat = model.recording, chat !== model.selection { return "Stop listening in “\(chat.record.title)” (⌘R)" }
        if model.listening { return "Stop listening. What was heard stays in this chat (⌘R)" }
        return model.selection == nil ? "Start a new chat and listen, transcribed on this Mac (⌘R)"
            : "Listen into this chat, transcribed on this Mac (⌘R)"
    }
}

/// Pasting files or a picture with ⌘V attaches them, even while the question field has the focus; text still pastes
/// into the field as usual.
private struct PasteCatcher: NSViewRepresentable {
    var onPaste: ([URL]) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) { view.onPaste = onPaste }

    final class CatcherView: NSView {
        var onPaste: (([URL]) -> Void)?
        private var monitor: Any?

        // It only watches for ⌘V; clicks go to the views on top.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                      event.charactersIgnoringModifiers == "v" else { return event }
                let window = event.window
                // Local monitors run on the main thread.
                let attached = MainActor.assumeIsolated { () -> Bool in
                    guard let self, window === self.window else { return false }
                    let files = Attachments.fromPasteboard()
                    guard !files.isEmpty else { return false }
                    self.onPaste?(files)
                    return true
                }
                return attached ? nil : event
            }
        }
    }
}
