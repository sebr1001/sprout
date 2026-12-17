import AppKit
import SproutCore

/// Asks GitHub for the latest release when Sprout starts. When it is newer, Sprout installs it over itself (with
/// "Update automatically" on, the default) or offers its download. Sends nothing but the requests themselves; offline
/// or on any error it stays silent, and if installing fails it falls back to offering the download.
enum UpdateCheck {
    static let automaticKey = "updatesAutomatically"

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
        let dmg = release.assets.first { $0.name.hasSuffix(".dmg") }?.browser_download_url

        if UserDefaults.standard.object(forKey: automaticKey) as? Bool ?? true, let dmg,
           await install(dmg, version: version) {
            let alert = NSAlert()
            alert.messageText = "Sprout \(version) is installed"
            alert.informativeText = "It starts the next time you open Sprout. Restarting now stops listening."
            alert.addButton(withTitle: "Restart Now")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { relaunch() }
            return
        }

        let alert = NSAlert()
        alert.messageText = "Sprout \(version) is available"
        alert.informativeText = "You have version \(current). Download the new version and replace Sprout in your Applications folder with it."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        NSWorkspace.shared.open(dmg ?? release.html_url)
    }

    /// Downloads the disk image, checks that the app in it is Sprout in that version, and puts it in place of this app.
    /// The running copy keeps going until it quits. Fails where this app's folder can't be written to, for example when
    /// it runs from the disk image or from Downloads, where macOS starts it from a hidden read-only copy.
    private static func install(_ dmg: URL, version: String) async -> Bool {
        let target = Bundle.main.bundleURL
        let fileManager = FileManager.default
        guard target.pathExtension == "app",
              fileManager.isWritableFile(atPath: target.deletingLastPathComponent().path),
              let (download, _) = try? await URLSession.shared.download(from: dmg) else { return false }
        let mount = Command.scratchFolder()
        defer {
            _ = Command.run("/usr/bin/hdiutil", ["detach", "-force", mount.path])
            try? fileManager.removeItem(at: download)
            try? fileManager.removeItem(at: mount)
        }
        guard Command.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, download.path],
                          timeout: 120).ok else { return false }
        let new = mount.appending(path: "Sprout.app")
        guard let info = Bundle(url: new)?.infoDictionary,
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version else { return false }
        // Copied next to the app first, so the swap happens on one volume and a broken copy never replaces a working app.
        let staged = target.deletingLastPathComponent().appending(path: ".Sprout-\(version).app")
        try? fileManager.removeItem(at: staged)
        guard Command.run("/usr/bin/ditto", [new.path, staged.path], timeout: 120).ok else {
            try? fileManager.removeItem(at: staged)
            return false
        }
        do {
            _ = try fileManager.replaceItemAt(target, withItemAt: staged)
            return true
        } catch {
            try? fileManager.removeItem(at: staged)
            return false
        }
    }

    /// Quits and opens the app again once this process has ended.
    @MainActor private static func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                             Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }
}
