import AppKit
import ImageIO
import UniformTypeIdentifiers
import SproutCore

/// Images and PDFs that go to Claude with a question: from the paperclip, dropped on the window or pasted.
enum Attachments {
    static let types: [UTType] = [.image, .pdf]

    static func isSupported(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return types.contains { type.conforms(to: $0) }
    }

    /// A file as Claude takes it: a PDF as it is, an image as PNG, JPEG, GIF or WebP of at most 2,000 pixels and
    /// 3.5 MB, converted when needed (such as iPhone photos in HEIC). nil for files Claude can't read.
    static func prepare(_ url: URL) -> ClaudeInput.File? {
        guard let type = UTType(filenameExtension: url.pathExtension), let data = try? Data(contentsOf: url) else { return nil }
        let name = url.lastPathComponent
        if type.conforms(to: .pdf) { return .init(mediaType: "application/pdf", data: data, name: name) }
        guard type.conforms(to: .image), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let side = max(properties?[kCGImagePropertyPixelWidth] as? Int ?? .max, properties?[kCGImagePropertyPixelHeight] as? Int ?? .max)
        let readable: [(UTType, String)] = [(.png, "image/png"), (.jpeg, "image/jpeg"), (.gif, "image/gif"), (.webP, "image/webp")]
        if let media = readable.first(where: { type.conforms(to: $0.0) })?.1, data.count <= 3_500_000, side <= 2000 {
            return .init(mediaType: media, data: data, name: name)
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2000,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // PNG keeps transparency, such as the corners of a window screenshot; everything else is smaller as JPEG.
        let transparent = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, (transparent ? UTType.png : .jpeg).identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return .init(mediaType: transparent ? "image/png" : "image/jpeg", data: output as Data, name: name)
    }

    /// Files copied in Finder, or a picture such as a screenshot taken with Control held. Empty when the clipboard
    /// holds text instead, which then pastes as usual.
    @MainActor static func fromPasteboard(_ pasteboard: NSPasteboard = .general) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return urls.filter(isSupported) }
        guard pasteboard.string(forType: .string) == nil,
              let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else { return [] }
        return save(imageData: data).map { [$0] } ?? []
    }

    /// Saves a pasted or dropped picture as a PNG in a temporary folder, until it is sent and copied into the chat.
    static func save(imageData data: Data) -> URL? {
        guard let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Sprout", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
        let url = folder.appending(path: FileNames.unique("Pasted image \(stamp).png",
                                                         taken: (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [],
                                                         isFile: true))
        return (try? png.write(to: url)) == nil ? nil : url
    }
}
