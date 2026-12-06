import Foundation

// MARK: Screenshots macOS saves to its screenshot folder

/// Notices screenshots that appear in a folder (where macOS saves them:
/// ⌘⇧3, ⌘⇧4, ⌘⇧5), so Collect takes the ordinary shortcuts too, not only
/// the copy-to-clipboard ones.
public struct ScreenshotWatch {
    public let folder: URL
    /// What screenshot names start with ("Screenshot", or the user's own
    /// `com.apple.screencapture name`), for files without macOS's mark.
    public let namePrefix: String
    /// Every image that has been looked at (the ones there at the start
    /// among them), and the size of each one still being written.
    private var seen: Set<String>
    private var pending: [String: Int] = [:]

    public init(folder: URL, namePrefix: String = "Screenshot") {
        self.folder = folder
        self.namePrefix = namePrefix
        seen = Set(Self.imageNames(in: folder))
    }

    /// Call every second or so. Returns each new screenshot once, after its
    /// file has stopped growing.
    public mutating func poll() -> [URL] {
        var ready: [URL] = []
        var waiting: [String: Int] = [:]
        for name in Self.imageNames(in: folder) where !seen.contains(name) {
            let url = folder.appendingPathComponent(name)
            let size = Self.fileSize(url)
            if size > 0, pending[name] == size {
                seen.insert(name)
                if Self.looksLikeScreenshot(url, prefix: namePrefix) { ready.append(url) }
            } else {
                waiting[name] = size
            }
        }
        pending = waiting
        return ready.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// macOS marks its screenshots (an extended attribute Spotlight reads);
    /// the name is the fallback.
    public static func looksLikeScreenshot(_ url: URL, prefix: String) -> Bool {
        if hasScreenCaptureMark(url) { return true }
        return !prefix.isEmpty && url.lastPathComponent.lowercased().hasPrefix(prefix.lowercased())
    }

    public static let screenCaptureMark = "com.apple.metadata:kMDItemIsScreenCapture"

    public static func hasScreenCaptureMark(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, screenCaptureMark, nil, 0, 0, 0) >= 0
        }
    }

    static func imageNames(in folder: URL) -> [String] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return urls.filter(ImageLoading.isImageFile).map(\.lastPathComponent)
    }

    static func fileSize(_ url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? -1
    }
}

// MARK: Searching the library

/// One page of a PDF's text.
public struct SearchPage: Equatable, Sendable {
    public let number: Int
    public let text: String

    public init(number: Int, text: String) {
        self.number = number
        self.text = text
    }
}

/// What a search looks through for one file or folder: its name, and for a
/// PDF the text of its pages.
public struct SearchDocument: Sendable {
    public let url: URL
    public let kind: LibraryNode.Kind
    public let name: String
    public let pages: [SearchPage]

    public init(url: URL, kind: LibraryNode.Kind, name: String, pages: [SearchPage] = []) {
        self.url = url
        self.kind = kind
        self.name = name
        self.pages = pages
    }
}

public struct SearchHit: Equatable, Identifiable, Sendable {
    public let url: URL
    public let kind: LibraryNode.Kind
    /// The name matched (such hits come first).
    public let nameMatch: Bool
    /// The first page whose text matched, and the words around the match.
    public let page: Int?
    public let snippet: String?

    public var id: String { url.path }
}

/// Finds PDFs by what they say ("which one had the Vista fund table"), and
/// PDFs, screenshots and folders by name. Every word typed must appear, in
/// the name or somewhere in the text; case and accents are ignored.
public enum LibrarySearch {
    /// Gathers what there is to search. A PDF's text comes from the `.md`
    /// saved beside it; one without a text file is read with `pdfText`.
    /// `excluding` (the used-screenshots storage) is left out.
    public static func documents(for nodes: [LibraryNode], excluding: URL? = nil,
                                 pdfText: (URL) -> [SearchPage] = { _ in [] }) -> [SearchDocument] {
        let skip = excluding?.standardizedFileURL.path
        var documents: [SearchDocument] = []
        func walk(_ list: [LibraryNode]) {
            for node in list {
                if let skip, node.url.standardizedFileURL.path == skip { continue }
                switch node.kind {
                case .folder:
                    documents.append(SearchDocument(url: node.url, kind: .folder, name: node.name))
                    walk(node.children ?? [])
                case .image:
                    documents.append(SearchDocument(url: node.url, kind: .image, name: node.name))
                case .pdf:
                    var pages: [SearchPage] = []
                    if node.hasText, let text = try? String(contentsOf: Library.sidecar(of: node.url), encoding: .utf8) {
                        pages = Self.pages(ofMarkdown: text)
                    }
                    if pages.isEmpty { pages = pdfText(node.url) }
                    documents.append(SearchDocument(url: node.url, kind: .pdf, name: node.name, pages: pages))
                }
            }
        }
        walk(nodes)
        return documents
    }

    /// Splits a PDF's text file at its "## Page N — name" headings.
    public static func pages(ofMarkdown text: String) -> [SearchPage] {
        var pages: [SearchPage] = []
        var number = 0
        var lines: [Substring] = []
        func flush() {
            if number > 0 {
                pages.append(SearchPage(number: number, text: lines.joined(separator: "\n")))
            }
            lines = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## Page "), let found = Int(line.dropFirst(8).prefix(while: \.isNumber)) {
                flush()
                number = found
            } else if number > 0 {
                lines.append(line)
            }
        }
        flush()
        return pages
    }

    public static func search(_ query: String, in documents: [SearchDocument], limit: Int = 100) -> [SearchHit] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var byName: [SearchHit] = []
        var byText: [SearchHit] = []
        for document in documents {
            let inName = words.allSatisfy { document.name.range(of: $0, options: options) != nil }
            let found = inName || words.allSatisfy { word in
                document.name.range(of: word, options: options) != nil
                    || document.pages.contains { $0.text.range(of: word, options: options) != nil }
            }
            guard found else { continue }
            var page: Int?
            var snippet: String?
            pages: for candidate in document.pages {
                for word in words {
                    if let range = candidate.text.range(of: word, options: options) {
                        page = candidate.number
                        snippet = Self.snippet(of: candidate.text, around: range)
                        break pages
                    }
                }
            }
            let hit = SearchHit(url: document.url, kind: document.kind, nameMatch: inName, page: page, snippet: snippet)
            if inName {
                byName.append(hit)
            } else {
                byText.append(hit)
            }
        }
        return Array((byName + byText).prefix(limit))
    }

    /// The words around a match, on one line.
    static func snippet(of text: String, around range: Range<String.Index>) -> String {
        let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
        var piece = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if start > text.startIndex { piece = "…" + piece }
        if end < text.endIndex { piece += "…" }
        return piece
    }
}
