import SwiftUI

/// Subjects and their chats on the left, the chat on screen on the right.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var typedName = ""

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 360)
        } detail: {
            ChatScreen()
        }
        .alert(namingTitle, isPresented: namingShown) {
            TextField("Name", text: $typedName)
            Button(namingAction) {
                if let naming = model.naming { model.name(naming, typedName) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .newSubject = model.naming {
                Text("A subject keeps chats together, such as all lessons of one school subject.")
            }
        }
        // Renaming starts from the current name.
        .onChange(of: namingShown.wrappedValue) {
            switch model.naming {
            case .subject(let subject): typedName = subject.name
            case .chat(let chat): typedName = chat.record.title
            default: typedName = ""
            }
        }
        .task { await model.refreshAccount() }
    }

    private var namingShown: Binding<Bool> {
        Binding(get: { model.naming != nil }, set: { if !$0 { model.naming = nil } })
    }

    private var namingTitle: String {
        switch model.naming {
        case .subject: "Rename Subject"
        case .chat: "Rename Chat"
        default: "New Subject"
        }
    }

    private var namingAction: String {
        if case .newSubject = model.naming { return "Create" }
        return "Rename"
    }
}

/// Colors for the dark and light appearance, as in Lectern.
enum Palette {
    static let background = adaptive(dark: (0.09, 0.09, 0.09), light: (1, 1, 1))
    static let text = adaptive(dark: textDark, light: textLight)
    static let label = adaptive(dark: (0.64, 0.64, 0.62), light: (0.40, 0.40, 0.38))
    /// The green of the app icon, for text, icons and marks: its bright mint on dark, a deeper green on light, where
    /// mint would be too pale to read. Also the app's tint.
    static let accent = adaptive(dark: (0.42, 0.94, 0.56), light: (0.10, 0.56, 0.28))
    /// The icon's mint, for main buttons, with `ink` on it as in the icon.
    static let mint = Color(.sRGB, red: 0.42, green: 0.94, blue: 0.56)
    /// The icon's dark green, for text and symbols on `mint`.
    static let ink = Color(.sRGB, red: 0.05, green: 0.11, blue: 0.07)

    private static let textDark = (0.93, 0.93, 0.91), textLight = (0.10, 0.10, 0.09)

    /// The text color for one appearance, for pictures that can't adapt, such as typeset formulas.
    static func textColor(dark: Bool) -> NSColor {
        let c = dark ? textDark : textLight
        return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
    }

    static func adaptive(dark: (Double, Double, Double), light: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// The reading column for answers: Avenir Next, as in Lectern, with open shapes that are easy to read at a glance.
struct Column: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.custom("Avenir Next", size: 20))
            .lineSpacing(5)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
    }
}

/// Height of everything in the bar at the bottom.
let barHeight = 40.0

/// A Liquid Glass capsule as tall as the bar; with only an icon inside it is a circle. A tinted one is a main action,
/// its label in `ink`; disabled, it loses the tint.
struct GlassPill: ButtonStyle {
    var tint: Color?
    var ink: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        GlassPillBody(configuration: configuration, tint: tint, ink: ink)
    }
}

extension ButtonStyle where Self == GlassPill {
    /// A main action in the icon's mint, labeled in its dark green.
    static var green: GlassPill { GlassPill(tint: Palette.mint, ink: Palette.ink) }
}

private struct GlassPillBody: View {
    let configuration: ButtonStyleConfiguration
    let tint: Color?
    let ink: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let tint = isEnabled ? self.tint : nil
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(!isEnabled ? Palette.label : tint == nil ? Palette.text : ink)
            .frame(minWidth: barHeight, minHeight: barHeight)
            .contentShape(.capsule)
            .glassEffect(tint.map { .regular.tint($0).interactive() } ?? .regular.interactive(), in: .capsule)
    }
}
