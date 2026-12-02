import Foundation

/// A folder or a saved PDF in the library (a plain folder on disk).
public struct LibraryNode: Identifiable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let isFolder: Bool
    /// A PDF whose recognised-text file (`Name.md`) sits next to it.
    public let hasText: Bool
    public let modified: Date
    /// Folders only (empty for an empty folder); nil for files.
    public let children: [LibraryNode]?

    public var name: String {
        isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    }

    public init(url: URL, isFolder: Bool, hasText: Bool, modified: Date, children: [LibraryNode]?) {
        self.url = url
        self.isFolder = isFolder
        self.hasText = hasText
        self.modified = modified
        self.children = children
    }
}

public enum LibraryError: LocalizedError, Equatable {
    case invalidName
    case alreadyExists(String)
    case intoItself
    case notAFolder(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName: return "That name can’t be used."
        case .alreadyExists(let name): return "“\(name)” already exists there."
        case .intoItself: return "A folder can’t be moved into itself."
        case .notAFolder(let name): return "“\(name)” isn’t a folder."
        }
    }
}

/// The library is an ordinary folder tree, so Finder, Claude Code and Codex
/// see exactly what the app shows. A PDF's `.md` text file always travels
/// with it: renamed, moved, copied and trashed together.
public enum Library {
    public static func defaultRoot() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        return documents.appendingPathComponent("Screenshot PDFs", isDirectory: true)
    }

    // MARK: Reading

    /// Folders first (A–Z), then PDFs (newest first). Other files are left out.
    public static func scan(_ folder: URL, depth: Int = 0) -> [LibraryNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        let names = Set(items.map { $0.lastPathComponent.lowercased() })
        var folders: [LibraryNode] = []
        var files: [LibraryNode] = []
        for item in items {
            let values = try? item.resourceValues(forKeys: Set(keys))
            let modified = values?.contentModificationDate ?? .distantPast
            if values?.isDirectory == true {
                if values?.isPackage == true { continue }
                let children = depth < 12 ? scan(item, depth: depth + 1) : []
                folders.append(LibraryNode(url: item, isFolder: true, hasText: false, modified: modified, children: children))
            } else if item.pathExtension.lowercased() == "pdf" {
                let text = item.deletingPathExtension().appendingPathExtension("md").lastPathComponent.lowercased()
                files.append(LibraryNode(url: item, isFolder: false, hasText: names.contains(text), modified: modified, children: nil))
            }
        }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        files.sort { $0.modified > $1.modified }
        return folders + files
    }

    /// Folder names from the root down to `folder` ([] for the root itself).
    public static func relativeComponents(of folder: URL, root: URL) -> [String] {
        let rootPath = root.standardizedFileURL.path
        let path = folder.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return [] }
        return path.dropFirst(rootPath.count + 1).split(separator: "/").map(String.init)
    }

    public static func contains(_ url: URL, root: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/")
    }

    // MARK: Naming

    /// A name that is safe as a file name: no slashes or colons, no leading
    /// dot (that would hide the file), single spaces, at most 120 characters.
    public static func sanitize(_ name: String) -> String {
        var text = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        text = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        while text.hasPrefix(".") { text.removeFirst() }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.count > 120 { text = String(text.prefix(120)).trimmingCharacters(in: .whitespaces) }
        return text
    }

    /// "KKR - Portfolio 2026-12-02": the folder name first (unless the name
    /// already starts with it), then the name, then the date.
    public static func fileName(name: String, folderName: String?, date: Date?) -> String {
        let cleanName = sanitize(name)
        var parts: [String] = []
        if let folderName, !folderName.isEmpty,
           !cleanName.lowercased().hasPrefix(folderName.lowercased()) {
            parts.append(folderName)
        }
        if !cleanName.isEmpty { parts.append(cleanName) }
        if parts.isEmpty { parts.append("Screenshots") }
        var base = parts.joined(separator: " - ")
        if let date { base += " " + dayFormatter.string(from: date) }
        return sanitize(base)
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// `base.ext` in `folder`, or `base 2.ext`, `base 3.ext`… whichever is
    /// free. Names in `alsoFree` (other extensions) must be free too, so a
    /// PDF never lands next to someone else's text file.
    public static func uniqueURL(base: String, ext: String, in folder: URL, alsoFree: [String] = []) -> URL {
        let fileManager = FileManager.default
        var number = 1
        while true {
            let candidate = number == 1 ? base : "\(base) \(number)"
            let url = folder.appendingPathComponent(candidate).appendingPathExtension(ext)
            let clash = fileManager.fileExists(atPath: url.path) || alsoFree.contains {
                fileManager.fileExists(atPath: folder.appendingPathComponent(candidate).appendingPathExtension($0).path)
            }
            if !clash { return url }
            number += 1
        }
    }

    static func uniqueFolderURL(base: String, in parent: URL) -> URL {
        var number = 1
        while true {
            let url = parent.appendingPathComponent(number == 1 ? base : "\(base) \(number)", isDirectory: true)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    public static func sidecar(of pdf: URL) -> URL {
        pdf.deletingPathExtension().appendingPathExtension("md")
    }

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    // MARK: Changing

    @discardableResult
    public static func createFolder(named name: String, in parent: URL) throws -> URL {
        let clean = sanitize(name)
        guard !clean.isEmpty else { throw LibraryError.invalidName }
        guard isFolder(parent) else { throw LibraryError.notAFolder(parent.lastPathComponent) }
        let url = uniqueFolderURL(base: clean, in: parent)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// Renames a folder or a PDF (its text file follows). Changing only the
    /// capitalisation works too.
    @discardableResult
    public static func rename(_ url: URL, to newName: String) throws -> URL {
        let clean = sanitize(newName)
        guard !clean.isEmpty else { throw LibraryError.invalidName }
        let folder = isFolder(url)
        let parent = url.deletingLastPathComponent()
        let target = folder
            ? parent.appendingPathComponent(clean, isDirectory: true)
            : parent.appendingPathComponent(clean).appendingPathExtension(url.pathExtension)
        if target.lastPathComponent == url.lastPathComponent { return url }
        let caseOnly = target.lastPathComponent.lowercased() == url.lastPathComponent.lowercased()
        let fileManager = FileManager.default
        if !caseOnly && fileManager.fileExists(atPath: target.path) {
            throw LibraryError.alreadyExists(target.lastPathComponent)
        }
        if !folder, fileManager.fileExists(atPath: sidecar(of: url).path), !caseOnly,
           fileManager.fileExists(atPath: sidecar(of: target).path) {
            throw LibraryError.alreadyExists(sidecar(of: target).lastPathComponent)
        }
        try moveAllowingCaseChange(url, to: target)
        if !folder, fileManager.fileExists(atPath: sidecar(of: url).path) {
            try moveAllowingCaseChange(sidecar(of: url), to: sidecar(of: target))
        }
        return target
    }

    /// Moves a folder or PDF (with its text file) into `folder`, adding " 2"
    /// to the name if something there already has it.
    @discardableResult
    public static func move(_ url: URL, into folder: URL) throws -> URL {
        guard isFolder(folder) else { throw LibraryError.notAFolder(folder.lastPathComponent) }
        let source = url.standardizedFileURL
        let destination = folder.standardizedFileURL
        if source.deletingLastPathComponent().path == destination.path { return url }
        if isFolder(url) {
            if destination.path == source.path || destination.path.hasPrefix(source.path + "/") {
                throw LibraryError.intoItself
            }
            let target = uniqueFolderURL(base: url.lastPathComponent, in: folder)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
        let target = uniqueURL(base: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension,
                               in: folder, alsoFree: ["md"])
        try FileManager.default.moveItem(at: url, to: target)
        if FileManager.default.fileExists(atPath: sidecar(of: url).path) {
            try FileManager.default.moveItem(at: sidecar(of: url), to: sidecar(of: target))
        }
        return target
    }

    /// Copies a PDF from outside the library in (its text file too, if any),
    /// leaving the original where it was.
    @discardableResult
    public static func copyIn(_ url: URL, into folder: URL) throws -> URL {
        guard isFolder(folder) else { throw LibraryError.notAFolder(folder.lastPathComponent) }
        let target = uniqueURL(base: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension,
                               in: folder, alsoFree: ["md"])
        try FileManager.default.copyItem(at: url, to: target)
        if FileManager.default.fileExists(atPath: sidecar(of: url).path) {
            try FileManager.default.copyItem(at: sidecar(of: url), to: sidecar(of: target))
        }
        return target
    }

    /// Moves to the Trash (recoverable), with the text file.
    public static func trash(_ url: URL) throws {
        let text = sidecar(of: url)
        let hadText = !isFolder(url) && FileManager.default.fileExists(atPath: text.path)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        if hadText { try FileManager.default.trashItem(at: text, resultingItemURL: nil) }
    }

    static func moveAllowingCaseChange(_ source: URL, to target: URL) throws {
        let fileManager = FileManager.default
        if source.lastPathComponent.lowercased() == target.lastPathComponent.lowercased() {
            // On a case-insensitive disk "a" and "A" are the same file; go
            // through a temporary name.
            let temporary = source.deletingLastPathComponent().appendingPathComponent(".rename-\(UUID().uuidString)")
            try fileManager.moveItem(at: source, to: temporary)
            try fileManager.moveItem(at: temporary, to: target)
        } else {
            try fileManager.moveItem(at: source, to: target)
        }
    }
}

/// Suggests a document name from what a screenshot says: the largest line of
/// real words (a page or company heading), not a big number or an icon label.
public enum NameSuggester {
    public static func suggest(from lines: [RecognizedLine], imageHeight: Int) -> String? {
        var best: (text: String, height: Double, top: Double)?
        for line in lines {
            let text = line.text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            guard text.count >= 3, text.count <= 80, letters >= 3,
                  Double(letters) / Double(text.count) >= 0.5
            else { continue }
            let height = Double(line.box.height) * Double(imageHeight)
            let top = Double(line.box.maxY)
            if let current = best {
                // Taller wins; among near-equals (within 10 %), the higher one.
                if height > current.height * 1.1 || (height >= current.height * 0.9 && top > current.top) {
                    best = (text, height, top)
                }
            } else {
                best = (text, height, top)
            }
        }
        guard var name = best?.text else { return nil }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;-–—|•·"))
        if name.count > 60 { name = String(name.prefix(60)).trimmingCharacters(in: .whitespaces) }
        name = Library.sanitize(name)
        return name.isEmpty ? nil : name
    }

    /// Reads the image's text on device and suggests a name from it.
    public static func suggest(forImageData data: Data) -> String? {
        guard let image = ImageLoading.decode(data) else { return nil }
        return suggest(from: TextRecognition.recognize(image), imageHeight: image.height)
    }
}
