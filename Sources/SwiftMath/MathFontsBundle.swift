import Foundation

// Sprout: SwiftMath (github.com/mgriebling/SwiftMath at f7ad032, 2026-12-08, MIT license, see LICENSE), copied into
// Sprout so that its fonts can live in the app's Resources folder. As a SwiftPM package, `swift build` would look for
// them only next to Sprout.app or in the build folder. This file and the three lookups that use it are the only changes.

/// The folder with the math fonts: in the app, where build.sh copies it to Contents/Resources, else in the source tree,
/// for `swift run` from the project folder. Not via #filePath, which would put this Mac's path into the app.
/// A plain folder rather than a .bundle, so that codesign takes it as resources.
enum MathFontsBundle {
    static let url: URL? = {
        let source = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "Resources")
        return [Bundle.main.resourceURL, source].compactMap { $0?.appending(path: "MathFonts") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }()
}
