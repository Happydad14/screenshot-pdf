import Foundation

/// What `Used Screenshots/<PDF name>/used.json` says: which PDF these
/// screenshots made, when, and which pages each one became.
public struct UsedRecord: Codable, Equatable, Sendable {
    public struct Shot: Codable, Equatable, Sendable {
        /// The file in the batch's folder, e.g. "02 KKR portfolio list.png".
        public var file: String
        /// Its name in the list when the PDF was saved.
        public var name: String
        /// Its pages in the PDF (1-based; a tall capture takes several).
        public var firstPage: Int
        public var lastPage: Int
        /// SHA-256 of the screenshot as it was added.
        public var digest: String
        /// Where in the library it was filed before it was used, if it was.
        public var movedFrom: String?

        public init(file: String, name: String, firstPage: Int, lastPage: Int, digest: String, movedFrom: String? = nil) {
            self.file = file
            self.name = name
            self.firstPage = firstPage
            self.lastPage = lastPage
            self.digest = digest
            self.movedFrom = movedFrom
        }
    }

    public var pdfName: String
    /// Relative to the library, or absolute for a PDF saved outside it.
    public var pdfPath: String
    /// Size and SHA-256 of the PDF as saved: they find it again after a
    /// rename or a move.
    public var pdfBytes: Int
    public var pdfDigest: String
    public var savedAt: Date
    public var pageCount: Int
    public var shots: [Shot]

    public init(pdfName: String, pdfPath: String, pdfBytes: Int, pdfDigest: String, savedAt: Date,
                pageCount: Int, shots: [Shot]) {
        self.pdfName = pdfName
        self.pdfPath = pdfPath
        self.pdfBytes = pdfBytes
        self.pdfDigest = pdfDigest
        self.savedAt = savedAt
        self.pageCount = pageCount
        self.shots = shots
    }
}

/// A screenshot that went into a PDF.
public struct UsedSource: Sendable {
    public let name: String
    public let data: Data
    public let digest: String
    /// Set when the screenshot is a file filed in the library: that file is
    /// moved into the storage instead of being written again.
    public let libraryFile: URL?

    public init(name: String, data: Data, digest: String, libraryFile: URL? = nil) {
        self.name = name
        self.data = data
        self.digest = digest
        self.libraryFile = libraryFile
    }
}

/// One PDF's used screenshots: their folder and its record.
public struct UsedBatch: Equatable, Sendable {
    public let folder: URL
    public let record: UsedRecord
}

/// The storage for screenshots that have been made into a PDF: a folder
/// "Used Screenshots" in the library, with one folder per PDF holding the
/// original screenshots in page order and a record of the PDF they made.
public enum UsedShots {
    public static let folderName = "Used Screenshots"
    public static let recordName = "used.json"
    public static let aboutName = "About these screenshots.md"

    public static func root(in library: URL) -> URL {
        library.appendingPathComponent(folderName, isDirectory: true)
    }

    public static func isRoot(_ url: URL, library: URL) -> Bool {
        url.standardizedFileURL.path == root(in: library).standardizedFileURL.path
    }

    /// True for the storage folder and everything in it.
    public static func isInside(_ url: URL, library: URL) -> Bool {
        isRoot(url, library: library) || Library.contains(url, root: root(in: library))
    }

    /// The pages each screenshot became, by its position among the sources.
    public static func pageRanges(sourceCount: Int, pages: [PageInfo]) -> [ClosedRange<Int>?] {
        var ranges = [ClosedRange<Int>?](repeating: nil, count: sourceCount)
        for (offset, page) in pages.enumerated() where page.sourceIndex >= 0 && page.sourceIndex < sourceCount {
            let number = offset + 1
            if let range = ranges[page.sourceIndex] {
                ranges[page.sourceIndex] = min(range.lowerBound, number)...max(range.upperBound, number)
            } else {
                ranges[page.sourceIndex] = number...number
            }
        }
        return ranges
    }

    /// Puts the screenshots of a just-saved PDF into the storage, numbered
    /// in page order, with the record. Screenshots filed in the library are
    /// moved; the others are written from their bytes.
    ///
    /// `replacing` is the batch of the PDF that was just saved over: it goes
    /// to the Trash (recoverable) and the new batch takes its folder name,
    /// so a PDF that is redone still has exactly one folder.
    @discardableResult
    public static func store(_ sources: [UsedSource], pages: [ClosedRange<Int>?], for pdf: URL, pageCount: Int,
                             library: URL, date: Date = Date(), replacing old: URL? = nil) throws -> UsedBatch {
        let fileManager = FileManager.default
        let usedRoot = root(in: library)
        try fileManager.createDirectory(at: usedRoot, withIntermediateDirectories: true)
        var base = Library.sanitize(pdf.deletingPathExtension().lastPathComponent)
        if base.isEmpty { base = "Screenshots" }
        let folder = Library.uniqueFolderURL(base: base, in: usedRoot)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)

        let digits = max(2, String(sources.count).count)
        var shots: [UsedRecord.Shot] = []
        for (index, source) in sources.enumerated() {
            var name = Library.sanitize(Library.imageBaseName(source.name))
            if name.isEmpty { name = "Screenshot" }
            if name.count > 80 { name = String(name.prefix(80)).trimmingCharacters(in: .whitespaces) }
            var ext = source.libraryFile?.pathExtension ?? ""
            if ext.isEmpty { ext = ImageLoading.fileExtension(for: source.data) ?? "png" }
            let number = String(format: "%0\(digits)d", index + 1)
            let target = folder.appendingPathComponent("\(number) \(name)").appendingPathExtension(ext)
            var movedFrom: String?
            if let file = source.libraryFile, fileManager.fileExists(atPath: file.path),
               (try? fileManager.moveItem(at: file, to: target)) != nil {
                movedFrom = relativePath(of: file, library: library)
            } else {
                try source.data.write(to: target, options: .withoutOverwriting)
            }
            let range = index < pages.count ? pages[index] : nil
            shots.append(UsedRecord.Shot(file: target.lastPathComponent, name: source.name,
                                         firstPage: range?.lowerBound ?? 0, lastPage: range?.upperBound ?? 0,
                                         digest: source.digest, movedFrom: movedFrom))
        }

        let pdfData = (try? Data(contentsOf: pdf, options: .mappedIfSafe)) ?? Data()
        let record = UsedRecord(pdfName: pdf.lastPathComponent, pdfPath: relativePath(of: pdf, library: library),
                                pdfBytes: pdfData.count, pdfDigest: ImageLoading.sha256(pdfData),
                                savedAt: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded()),
                                pageCount: pageCount, shots: shots)
        try encoder.encode(record).write(to: folder.appendingPathComponent(recordName), options: .atomic)
        try? about(record).write(to: folder.appendingPathComponent(aboutName), atomically: true, encoding: .utf8)
        if let old, isInside(old, library: library), !isRoot(old, library: library),
           old.standardizedFileURL.path != folder.standardizedFileURL.path,
           fileManager.fileExists(atPath: old.path) {
            try fileManager.trashItem(at: old, resultingItemURL: nil)
            try fileManager.moveItem(at: folder, to: old)
            return UsedBatch(folder: old, record: record)
        }
        return UsedBatch(folder: folder, record: record)
    }

    /// The record's text for a person (or Claude) looking in the folder.
    public static func about(_ record: UsedRecord) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "# Screenshots used for “\(record.pdfName)”\n\n"
        out += "Saved \(formatter.string(from: record.savedAt)) · \(record.pageCount) page\(record.pageCount == 1 ? "" : "s")"
        out += " · PDF at `\(record.pdfPath)` when it was saved.\n\n"
        out += "These are the original screenshots, in page order, kept so the PDF can be checked against them.\n\n"
        out += "| Pages | File | Name in the list |\n|---|---|---|\n"
        for shot in record.shots {
            let pages = shot.firstPage == shot.lastPage ? "\(shot.firstPage)" : "\(shot.firstPage)–\(shot.lastPage)"
            out += "| \(pages) | \(shot.file) | \(shot.name) |\n"
        }
        return out
    }

    public static func record(in folder: URL) -> UsedRecord? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(recordName)) else { return nil }
        return try? decoder.decode(UsedRecord.self, from: data)
    }

    /// Every batch in the storage, newest first.
    public static func batches(in library: URL) -> [UsedBatch] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root(in: library), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders
            .compactMap { folder in record(in: folder).map { UsedBatch(folder: folder, record: $0) } }
            .sorted { $0.record.savedAt > $1.record.savedAt }
    }

    /// The batch whose screenshots made `pdf`: by its contents (so a renamed
    /// or moved PDF is still found), else by where it was saved (a PDF
    /// edited since, e.g. annotated in Preview).
    public static func batch(for pdf: URL, among batches: [UsedBatch], library: URL) -> UsedBatch? {
        let size = fileSize(pdf)
        let sameSize = batches.filter { $0.record.pdfBytes == size }
        if !sameSize.isEmpty, let data = try? Data(contentsOf: pdf, options: .mappedIfSafe) {
            let digest = ImageLoading.sha256(data)
            if let hit = sameSize.first(where: { $0.record.pdfDigest == digest }) { return hit }
        }
        let path = relativePath(of: pdf, library: library)
        return batches.first { $0.record.pdfPath == path }
    }

    /// The batch a storage folder or one of its screenshots belongs to.
    public static func batch(containing url: URL, among batches: [UsedBatch]) -> UsedBatch? {
        let path = url.standardizedFileURL.path
        return batches.first {
            let folder = $0.folder.standardizedFileURL.path
            return path == folder || path.hasPrefix(folder + "/")
        }
    }

    /// Where the record's PDF is now: where it was saved, anywhere else in
    /// the library with the same contents, or nil when it is gone.
    public static func pdf(for record: UsedRecord, library: URL) -> URL? {
        let recorded = record.pdfPath.hasPrefix("/")
            ? URL(fileURLWithPath: record.pdfPath)
            : library.appendingPathComponent(record.pdfPath)
        if matches(recorded, record) { return recorded }
        if let enumerator = FileManager.default.enumerator(at: library, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator where Library.isPDF(url) && matches(url, record) {
                return url
            }
        }
        return FileManager.default.fileExists(atPath: recorded.path) ? recorded : nil
    }

    static func matches(_ url: URL, _ record: UsedRecord) -> Bool {
        guard fileSize(url) == record.pdfBytes, record.pdfBytes > 0,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        return ImageLoading.sha256(data) == record.pdfDigest
    }

    static func fileSize(_ url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? -1
    }

    static func relativePath(of url: URL, library: URL) -> String {
        guard Library.contains(url, root: library) else { return url.standardizedFileURL.path }
        return Library.relativeComponents(of: url, root: library).joined(separator: "/")
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        // Paths stay readable ("KKR/Deck.pdf", not "KKR\/Deck.pdf").
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// The list as it was when the app last ran, so a quit, a closed window or a
/// crash never loses screenshots that exist nowhere else (a copied
/// screenshot is only ever in the list).
public struct SessionFile: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var digest: String
        public var ext: String
        public var name: String
        /// The file it was added from, if any.
        public var source: String?
        /// The PDF it was last saved into, if any.
        public var savedIn: String?

        public var fileName: String { "\(digest).\(ext)" }

        public init(digest: String, ext: String, name: String, source: String? = nil, savedIn: String? = nil) {
            self.digest = digest
            self.ext = ext
            self.name = name
            self.source = source
            self.savedIn = savedIn
        }
    }

    public var batchName: String
    public var entries: [Entry]
    /// Set while a PDF is being redone: the PDF that Save replaces, and the
    /// folder of its kept screenshots.
    public var rebuildingPDF: String?
    public var rebuildingFrom: String?

    public init(batchName: String = "", entries: [Entry] = [], rebuildingPDF: String? = nil, rebuildingFrom: String? = nil) {
        self.batchName = batchName
        self.entries = entries
        self.rebuildingPDF = rebuildingPDF
        self.rebuildingFrom = rebuildingFrom
    }
}

public enum SessionStore {
    public static let manifestName = "session.json"

    public static func defaultFolder() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Screenshot PDF/Session", isDirectory: true)
    }

    /// Writes the images not yet in `folder`, then the list, then removes
    /// images the list no longer holds.
    public static func write(_ session: SessionFile, data: (SessionFile.Entry) -> Data?, to folder: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var keep: Set<String> = [manifestName]
        for entry in session.entries {
            keep.insert(entry.fileName)
            let url = folder.appendingPathComponent(entry.fileName)
            if !fileManager.fileExists(atPath: url.path), let bytes = data(entry) {
                try bytes.write(to: url, options: .atomic)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(session).write(to: folder.appendingPathComponent(manifestName), options: .atomic)
        for name in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(name) {
            try? fileManager.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    public static func read(from folder: URL) -> SessionFile? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(manifestName)) else { return nil }
        return try? JSONDecoder().decode(SessionFile.self, from: data)
    }

    public static func data(for entry: SessionFile.Entry, in folder: URL) -> Data? {
        try? Data(contentsOf: folder.appendingPathComponent(entry.fileName))
    }
}
