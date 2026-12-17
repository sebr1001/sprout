import AppKit
import SproutCore

/// Asks GitHub for the latest release and offers its download when it is newer than this copy of Sprout.
/// Sends nothing but the request itself; offline or on any error it stays silent.
enum UpdateCheck {
    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let html_url: URL
        let assets: [Asset]
    }

    @MainActor static func run() async {
        guard let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              let (data, _) = try? await URLSession.shared.data(from: URL(string: "https://api.github.com/repos/sebr1001/sprout/releases/latest")!),
              let release = try? JSONDecoder().decode(Release.self, from: data),
              isNewer(tag: release.tag_name, than: current) else { return }
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        let alert = NSAlert()
        alert.messageText = "Sprout \(version) is available"
        alert.informativeText = "You have version \(current). Download the new version and replace Sprout in your Applications folder with it."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.open(release.assets.first { $0.name.hasSuffix(".dmg") }?.browser_download_url ?? release.html_url)
    }
}
