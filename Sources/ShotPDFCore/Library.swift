import Foundation
import UniformTypeIdentifiers

/// A folder, a saved PDF or a screenshot in the library (a plain folder on disk).
public struct LibraryNode: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case folder, pdf, image
    }

    public var id: String { url.path }
    public let url: URL
    public let kind: Kind
    /// A PDF whose recognised-text file (`Name.md`) sits next to it.
    public let hasText: Bool
    public let modified: Date
    /// Folders only (empty for an empty folder); nil for files.
    public let children: [LibraryNode]?

    public var isFolder: Bool { kind == .folder }

    public var name: String {
        isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    }

    public init(url: URL, kind: Kind, hasText: Bool, modified: Date, children: [LibraryNode]?) {
        self.url = url
        self.kind = kind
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
/// see exactly what the app shows. It holds PDFs and screenshots. A PDF's
/// `.md` text file always travels with it: renamed, moved, copied and
/// trashed together.
public enum Library {
    public static func defaultRoot() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        return documents.appendingPathComponent("Screenshot PDFs", isDirectory: true)
    }

    // MARK: Reading

    /// Folders first (A–Z), then PDFs and screenshots (newest first). Other
    /// files (the PDFs' `.md` text files among them) are left out.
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
                folders.append(LibraryNode(url: item, kind: .folder, hasText: false, modified: modified, children: children))
            } else if isPDF(item) {
                let text = item.deletingPathExtension().appendingPathExtension("md").lastPathComponent.lowercased()
                files.append(LibraryNode(url: item, kind: .pdf, hasText: names.contains(text), modified: modified, children: nil))
            } else if ImageLoading.isImageFile(item) {
                files.append(LibraryNode(url: item, kind: .image, hasText: false, modified: modified, children: nil))
            }
        }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        files.sort { $0.modified > $1.modified }
        // The storage for used screenshots goes last, under everything else.
        if depth == 0, let used = folders.firstIndex(where: { $0.url.lastPathComponent == UsedShots.folderName }) {
            let storage = folders.remove(at: used)
            return folders + files + [storage]
        }
        return folders + files
    }

    /// The name the sidebar shows. The app names a PDF saved into "KKR"
    /// "KKR - Portfolio 2026-12-02"; inside that folder the "KKR - " says
    /// nothing, and in a narrow sidebar it pushes the part that tells files
    /// apart out of view.
    public static func displayName(of node: LibraryNode, root: URL) -> String {
        let name = node.name
        guard !node.isFolder else { return name }
        let parent = node.url.deletingLastPathComponent()
        guard parent.standardizedFileURL.path != root.standardizedFileURL.path else { return name }
        let prefix = parent.lastPathComponent + " - "
        guard name.count > prefix.count, name.lowercased().hasPrefix(prefix.lowercased()) else { return name }
        return String(name.dropFirst(prefix.count))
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

    public static func isPDF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    /// What can be filed in the library: PDFs, screenshots (any image) and
    /// folders.
    public static func isImportable(_ url: URL) -> Bool {
        isPDF(url) || ImageLoading.isImageFile(url) || isFolder(url)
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

    /// A PDF's text file, when it has one. Screenshots have none, even when
    /// a `.md` of the same name happens to sit next to them.
    static func existingSidecar(of url: URL) -> URL? {
        guard isPDF(url) else { return nil }
        let text = sidecar(of: url)
        return FileManager.default.fileExists(atPath: text.path) ? text : nil
    }

    /// "Screenshot 2026-12-06 at 10.15.32.png" → "Screenshot 2026-12-06 at
    /// 10.15.32"; names without an image extension are kept whole.
    public static func imageBaseName(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return name }
        let ext = String(name[name.index(after: dot)...]).lowercased()
        guard !ext.isEmpty, !ext.contains(" "),
              let type = UTType(filenameExtension: ext), type.conforms(to: .image)
        else { return name }
        return String(name[..<dot])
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
        let text = folder ? nil : existingSidecar(of: url)
        if text != nil, !caseOnly, fileManager.fileExists(atPath: sidecar(of: target).path) {
            throw LibraryError.alreadyExists(sidecar(of: target).lastPathComponent)
        }
        try moveAllowingCaseChange(url, to: target)
        if let text {
            try moveAllowingCaseChange(text, to: sidecar(of: target))
        }
        return target
    }

    /// Moves a folder, PDF (with its text file) or screenshot into `folder`,
    /// adding " 2" to the name if something there already has it.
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
        let text = existingSidecar(of: url)
        let target = uniqueURL(base: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension,
                               in: folder, alsoFree: isPDF(url) ? ["md"] : [])
        try FileManager.default.moveItem(at: url, to: target)
        if let text {
            try FileManager.default.moveItem(at: text, to: sidecar(of: target))
        }
        return target
    }

    /// Copies a PDF (with its text file), a screenshot or a whole folder into
    /// `folder`, leaving the original where it was.
    @discardableResult
    public static func copyIn(_ url: URL, into folder: URL) throws -> URL {
        guard isFolder(folder) else { throw LibraryError.notAFolder(folder.lastPathComponent) }
        if isFolder(url) {
            let source = url.standardizedFileURL.path
            let destination = folder.standardizedFileURL.path
            if destination == source || destination.hasPrefix(source + "/") { throw LibraryError.intoItself }
            let target = uniqueFolderURL(base: url.lastPathComponent, in: folder)
            try FileManager.default.copyItem(at: url, to: target)
            return target
        }
        let text = existingSidecar(of: url)
        let target = uniqueURL(base: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension,
                               in: folder, alsoFree: isPDF(url) ? ["md"] : [])
        try FileManager.default.copyItem(at: url, to: target)
        if let text {
            try FileManager.default.copyItem(at: text, to: sidecar(of: target))
        }
        return target
    }

    /// Writes image bytes (a screenshot from the list, an image dragged from
    /// a browser) into `folder` as a file called `name`, never overwriting.
    @discardableResult
    public static func addImage(_ data: Data, named name: String, into folder: URL) throws -> URL {
        guard isFolder(folder) else { throw LibraryError.notAFolder(folder.lastPathComponent) }
        let ext = ImageLoading.fileExtension(for: data) ?? "png"
        var base = sanitize(imageBaseName(name))
        if base.isEmpty { base = "Screenshot" }
        let url = uniqueURL(base: base, ext: ext, in: folder)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Moves to the Trash (recoverable), with a PDF's text file.
    public static func trash(_ url: URL) throws {
        let text = isFolder(url) ? nil : existingSidecar(of: url)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        if let text { try FileManager.default.trashItem(at: text, resultingItemURL: nil) }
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
