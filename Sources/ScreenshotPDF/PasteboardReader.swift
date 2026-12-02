import AppKit
import ShotPDFCore
import UniformTypeIdentifiers

/// Something to add to the list: image bytes (clipboard, drag from a browser)
/// or a file or folder on disk.
enum ShotInput {
    case data(Data, name: String)
    case file(URL)
}

enum PasteboardReader {
    static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png,
        NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        NSPasteboard.PasteboardType(UTType.heic.identifier),
        .tiff,
    ]

    static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    static func isUsable(_ url: URL) -> Bool {
        ImageLoading.isFolder(url) || ImageLoading.isImageFile(url)
    }

    /// True when ⌘V should add screenshots rather than paste text.
    static func hasImages(_ pasteboard: NSPasteboard) -> Bool {
        let urls = fileURLs(on: pasteboard)
        // Files copied in Finder come with their icons as TIFF; never take
        // the icon for the picture.
        if !urls.isEmpty { return urls.contains(where: isUsable) }
        return pasteboard.availableType(from: imageTypes) != nil
    }

    static func inputs(from pasteboard: NSPasteboard, label: String) -> [ShotInput] {
        let urls = fileURLs(on: pasteboard)
        if !urls.isEmpty {
            return urls.filter(isUsable).map { ShotInput.file($0) }
        }
        let stamp = timeFormatter.string(from: Date())
        var inputs: [ShotInput] = []
        for item in pasteboard.pasteboardItems ?? [] {
            if let type = item.availableType(from: imageTypes), let data = item.data(forType: type) {
                inputs.append(.data(data, name: "\(label) \(stamp)"))
            }
        }
        guard inputs.count > 1 else { return inputs }
        var numbered: [ShotInput] = []
        for (index, input) in inputs.enumerated() {
            if case .data(let data, let name) = input {
                numbered.append(.data(data, name: "\(name) (\(index + 1))"))
            } else {
                numbered.append(input)
            }
        }
        return numbered
    }

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH.mm.ss"
        return formatter
    }()
}

extension NSItemProvider {
    func loadFileURL() async -> URL? {
        guard hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    func loadImageData() async -> Data? {
        for type in [UTType.png, .jpeg, .heic, .tiff, .image] where hasItemConformingToTypeIdentifier(type.identifier) {
            let data: Data? = await withCheckedContinuation { continuation in
                _ = loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                    continuation.resume(returning: data)
                }
            }
            if let data { return data }
        }
        return nil
    }
}
