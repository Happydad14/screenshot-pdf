import AppKit
import OSLog
import ShotPDFCore
import UniformTypeIdentifiers

/// Drag-and-drop decisions, for Console.app or `log show --predicate
/// 'subsystem == "io.github.happydad14.screenshot-pdf"'`. Kinds and counts
/// only, never file or folder names.
let dragLog = Logger(subsystem: "io.github.happydad14.screenshot-pdf", category: "drag")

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
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
        // Finder can hand over file reference URLs (file:///.file/id=…), which
        // have no usable name or extension; turn them into path URLs.
        return urls.map { ($0 as NSURL).filePathURL ?? $0 }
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

/// What a drag carries, in order of preference: files on disk (Finder, the
/// library, this app's list), files the source still has to write (the
/// floating thumbnail after a screenshot, Photos, Mail), or image bytes (an
/// image dragged out of a browser).
enum DropContent {
    case files([URL])
    case promises([NSFilePromiseReceiver])
    case images([Data])
}

enum DropReader {
    /// Everything the list and the library sidebar accept.
    static var types: [NSPasteboard.PasteboardType] {
        [.fileURL]
            + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
            + PasteboardReader.imageTypes
    }

    /// A quick check while a drag hovers (reads no image bytes).
    static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: types) != nil
    }

    /// "files", "promises", "images" or "nothing usable", for the log.
    static func describe(_ pasteboard: NSPasteboard) -> String {
        switch content(of: pasteboard) {
        case .files(let urls)?: return "\(urls.count) file(s)"
        case .promises(let receivers)?: return "\(receivers.count) promise(s)"
        case .images(let images)?: return "\(images.count) image(s)"
        case nil: return "nothing usable"
        }
    }

    static func content(of pasteboard: NSPasteboard) -> DropContent? {
        let urls = PasteboardReader.fileURLs(on: pasteboard)
        if !urls.isEmpty { return .files(urls) }
        if let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
            as? [NSFilePromiseReceiver], !receivers.isEmpty {
            return .promises(receivers)
        }
        var images: [Data] = []
        for item in pasteboard.pasteboardItems ?? [] {
            if let type = item.availableType(from: PasteboardReader.imageTypes), let data = item.data(forType: type) {
                images.append(data)
            }
        }
        return images.isEmpty ? nil : .images(images)
    }

    /// Has the source write its promised files into a private temporary
    /// folder, then hands their URLs (in name order, which for screenshots is
    /// the order they were taken) to `completion` on the main thread.
    static func receive(_ receivers: [NSFilePromiseReceiver], completion: @escaping @MainActor ([URL]) -> Void) {
        let folder = dropFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let collector = PromiseCollector()
        let group = DispatchGroup()
        for receiver in receivers {
            group.enter()
            let first = OnceFlag()
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promiseQueue) { url, error in
                if error == nil { collector.add(url) }
                if first.claim() { group.leave() }
            }
        }
        group.notify(queue: .main) {
            let urls = collector.sorted()
            Task { @MainActor in completion(urls) }
        }
    }

    /// Where this app writes screenshots dragged out of the list, and where
    /// promised files arrive. Both are cleared at launch.
    static let dragFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ScreenshotPDF-drag", isDirectory: true)
    static let dropFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ScreenshotPDF-drop", isDirectory: true)

    static func clearTemporaryFiles() {
        try? FileManager.default.removeItem(at: dragFolder)
        try? FileManager.default.removeItem(at: dropFolder)
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.name = "Screenshot PDF promised files"
        return queue
    }()
}

/// Collects promised files as they arrive on the promise queue.
final class PromiseCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func add(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func sorted() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

/// True the first time `claim()` is called, false after.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
