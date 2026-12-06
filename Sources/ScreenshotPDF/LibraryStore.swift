import AppKit
import ShotPDFCore
import SwiftUI
import UniformTypeIdentifiers

/// The library sidebar's state: a plain folder tree (by default
/// ~/Documents/Screenshot PDFs) holding saved PDFs and filed screenshots.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var root: URL
    @Published private(set) var nodes: [LibraryNode] = []
    /// Bumped on every reload, so the sidebar knows to redraw.
    @Published private(set) var revision = 0
    /// The selected sidebar row (a path). Its folder, or a file's folder, is
    /// where ⌘S saves.
    @Published var selection: String?
    /// Every selected sidebar row (paths, top to bottom), kept in step by the
    /// outline. The action panel under the tree works on these.
    @Published var selectedIDs: [String] = []

    // Naming options, remembered between launches.
    @Published var prefixFolderName = LibraryStore.bool("prefixFolderName", default: true) {
        didSet { UserDefaults.standard.set(prefixFolderName, forKey: "prefixFolderName") }
    }
    @Published var addDate = LibraryStore.bool("addDate", default: true) {
        didSet { UserDefaults.standard.set(addDate, forKey: "addDate") }
    }

    /// After a save, the screenshots that went into the PDF are kept in
    /// "Used Screenshots" with a record of it.
    @Published var keepUsed = LibraryStore.bool("keepUsedScreenshots", default: true) {
        didSet { UserDefaults.standard.set(keepUsed, forKey: "keepUsedScreenshots") }
    }

    // Prompts the sidebar shows; set from menus or context menus.
    @Published var newFolderParent: URL?
    @Published var renameTarget: LibraryNode?

    private var index: [String: LibraryNode] = [:]
    /// The folder the last scan was of (a new library folder always reloads).
    private var scannedRoot = ""

    nonisolated private static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }

    init() {
        if let path = UserDefaults.standard.string(forKey: "libraryPath") {
            root = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            root = Library.defaultRoot()
        }
        refresh()
    }

    var rootID: String { root.path }

    func node(_ id: String) -> LibraryNode? { index[id] }

    /// The selected folders, PDFs and screenshots (never the library itself).
    var selectedNodes: [LibraryNode] { selectedIDs.compactMap { index[$0] } }

    private var detailCache: [LibraryNode: FileDetails] = [:]

    /// Pages, pixels and size of a file, read once per version of the file.
    func details(for node: LibraryNode) -> FileDetails {
        if let hit = detailCache[node] { return hit }
        let details = Library.details(of: node.url)
        detailCache[node] = details
        return details
    }

    /// Where ⌘S saves: the selected folder, a selected file's folder, or the
    /// root (also when the selection is in the used-screenshots storage,
    /// which holds no PDFs).
    var saveFolder: URL {
        guard let selection, selection != rootID else { return root }
        if let node = index[selection] {
            let folder = node.isFolder ? node.url : node.url.deletingLastPathComponent()
            return UsedShots.isInside(folder, library: root) ? root : folder
        }
        return root
    }

    /// The file ⌘S would write now: the name, made unique in the save folder.
    func plannedURL(for name: String) -> URL {
        Library.uniqueURL(base: fileName(for: name), ext: "pdf", in: saveFolder, alsoFree: ["md"])
    }

    /// Selects a file or folder of the library in the sidebar, opening the
    /// folders above it. Returns false when it isn't in the library.
    @discardableResult
    func show(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard let id = index.keys.first(where: { URL(fileURLWithPath: $0).standardizedFileURL.path == path }) else {
            return false
        }
        selection = id
        return true
    }

    // MARK: Search

    /// What is typed in the sidebar's search field. While it isn't empty the
    /// sidebar lists `searchHits` instead of the tree.
    @Published var searchText = "" {
        didSet { if searchText != oldValue { runSearch() } }
    }
    @Published private(set) var searchHits: [SearchHit] = []
    @Published private(set) var searching = false
    /// Bumped by ⌘F: the sidebar puts the cursor in its search field.
    @Published var searchFocusRequests = 0

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Names and PDF text, read once per version of the library.
    private var searchDocuments: [SearchDocument]?
    private var searchGeneration = 0

    private func runSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        searchGeneration += 1
        guard !query.isEmpty else {
            searchHits = []
            searching = false
            return
        }
        searching = true
        let generation = searchGeneration
        let version = revision
        let known = searchDocuments
        let tree = nodes
        let storage = UsedShots.root(in: root)
        Task.detached(priority: .userInitiated) {
            let documents = known ?? LibrarySearch.documents(for: tree, excluding: storage, pdfText: { PDFText.pages(of: $0) })
            let hits = LibrarySearch.search(query, in: documents)
            await MainActor.run {
                LibraryStore.shared.finishSearch(hits, documents: documents, generation: generation, version: version)
            }
        }
    }

    private func finishSearch(_ hits: [SearchHit], documents: [SearchDocument], generation: Int, version: Int) {
        if version == revision, searchDocuments == nil { searchDocuments = documents }
        guard generation == searchGeneration else { return }
        searchHits = hits
        searching = false
    }

    // MARK: Used screenshots

    /// Every PDF's kept screenshots, newest first (re-read with the tree).
    private(set) var usedBatches: [UsedBatch] = []
    private var usedCache: [LibraryNode: UsedBatch] = [:]
    private var usedChecked: Set<LibraryNode> = []

    func isUsedStorage(_ url: URL) -> Bool { UsedShots.isRoot(url, library: root) }
    func isInUsedStorage(_ url: URL) -> Bool { UsedShots.isInside(url, library: root) }

    /// The kept screenshots of a PDF, if it has any.
    func usedBatch(for pdf: LibraryNode) -> UsedBatch? {
        guard pdf.kind == .pdf, !usedBatches.isEmpty else { return nil }
        if usedChecked.contains(pdf) { return usedCache[pdf] }
        let batch = UsedShots.batch(for: pdf.url, among: usedBatches, library: root)
        usedChecked.insert(pdf)
        usedCache[pdf] = batch
        return batch
    }

    /// The batch a folder or screenshot in the storage belongs to.
    func usedBatch(containing node: LibraryNode) -> UsedBatch? {
        guard isInUsedStorage(node.url), !isUsedStorage(node.url) else { return nil }
        return UsedShots.batch(containing: node.url, among: usedBatches)
    }

    func showUsed(_ batch: UsedBatch) {
        if !show(batch.folder) {
            refresh()
            if !show(batch.folder) { reveal(batch.folder) }
        }
    }

    /// Puts a PDF's kept screenshots back on the list; Save then replaces
    /// the PDF instead of making a new one.
    func redo(_ batch: UsedBatch) {
        guard let pdf = UsedShots.pdf(for: batch.record, library: root) else {
            ShotStore.shared.flash("“\(batch.record.pdfName)” is gone, so there is nothing to replace. Add to List makes a new PDF from these screenshots.",
                                   seconds: 10, warning: true)
            return
        }
        ShotStore.shared.beginRebuild(pdf: pdf, usedFolder: batch.folder)
    }

    /// Finds a batch's PDF, also after a rename or a move, and selects it.
    func showPDF(of batch: UsedBatch) {
        guard let pdf = UsedShots.pdf(for: batch.record, library: root) else {
            ShotStore.shared.flash("“\(batch.record.pdfName)” is gone: it was at \(batch.record.pdfPath) when it was saved",
                                   seconds: 10, warning: true)
            return
        }
        if !show(pdf) { reveal(pdf) }
    }

    var saveFolderPath: String {
        (["Library"] + Library.relativeComponents(of: saveFolder, root: root)).joined(separator: " › ")
    }

    /// The folder name that starts file names (none for the library root).
    var namePrefix: String? {
        guard prefixFolderName, saveFolder.standardizedFileURL.path != root.standardizedFileURL.path else { return nil }
        return saveFolder.lastPathComponent
    }

    func fileName(for name: String) -> String {
        Library.fileName(name: name, folderName: namePrefix, date: addDate ? Date() : nil)
    }

    /// Rescans the folder. The sidebar reloads only when something on disk
    /// changed: the app rescans each time it comes to the front, which can
    /// happen while a drag from another app is over a folder, and a reload
    /// then would bounce the drop.
    func refresh() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fresh = Library.scan(root)
        guard fresh != nodes || scannedRoot != root.path else { return }
        scannedRoot = root.path
        nodes = fresh
        var map: [String: LibraryNode] = [:]
        func walk(_ list: [LibraryNode]) {
            for node in list {
                map[node.id] = node
                if let children = node.children { walk(children) }
            }
        }
        walk(nodes)
        index = map
        detailCache = [:]
        usedBatches = UsedShots.batches(in: root)
        usedCache = [:]
        usedChecked = []
        searchDocuments = nil
        if let selection, selection != rootID, map[selection] == nil { self.selection = nil }
        revision += 1
        if isSearching { runSearch() }
    }

    func chooseRoot() {
        let panel = NSOpenPanel()
        panel.title = "Choose Library Folder"
        panel.prompt = "Use This Folder"
        panel.message = "Saved PDFs, filed screenshots and their folders live here. Pick an existing folder or create a new one."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = root.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        root = url
        UserDefaults.standard.set(url.path, forKey: "libraryPath")
        selection = nil
        refresh()
    }

    // MARK: Changes (errors are shown in the main window's status line)

    func createFolder(named name: String, in parent: URL) {
        perform {
            let url = try Library.createFolder(named: name, in: parent)
            refresh()
            selection = url.path
        }
    }

    func rename(_ node: LibraryNode, to name: String) {
        perform {
            let url = try Library.rename(node.url, to: name)
            ShotStore.shared.noteMoved(from: node.url, to: url)
            let wasSelected = selection == node.id
            refresh()
            if wasSelected { selection = url.path }
        }
    }

    /// Moves items to the Trash (recoverable), each PDF with its text file.
    /// An item inside a folder that is also going is left to its folder.
    func trash(_ urls: [URL]) {
        let ordered = urls.map(\.standardizedFileURL).sorted { $0.path.count < $1.path.count }
        var gone: [String] = []
        var count = 0
        do {
            for url in ordered where !gone.contains(where: { url.path.hasPrefix($0 + "/") }) {
                try Library.trash(url)
                gone.append(url.path)
                count += 1
            }
        } catch {
            ShotStore.shared.flash(error.localizedDescription, seconds: 8, warning: true)
        }
        refresh()
        if count == 1, let only = gone.first {
            ShotStore.shared.flash("Moved “\((only as NSString).lastPathComponent)” to the Trash")
        } else if count > 1 {
            ShotStore.shared.flash("Moved \(count) items to the Trash")
        }
    }

    /// Something dropped on a folder in the sidebar. Items already in the
    /// library move (or copy, with ⌥); PDFs, screenshots and folders from
    /// elsewhere are copied in; a screenshot's floating thumbnail (a promised
    /// file) is saved into the folder; dragged image bytes become a file.
    @discardableResult
    func acceptDrop(_ pasteboard: NSPasteboard, into folder: URL, copy: Bool, fromBatch: Bool) -> Bool {
        guard let content = DropReader.content(of: pasteboard) else { return false }
        switch content {
        case .files(let urls):
            let filed = accept(urls, into: folder, copy: copy)
            if filed > 0 && fromBatch {
                // The batch belongs here: ⌘S now saves its PDF into this folder too.
                selection = folder.standardizedFileURL.path == root.standardizedFileURL.path ? rootID : folder.path
                ShotStore.shared.flash("Filed \(filed) screenshot\(filed == 1 ? "" : "s") in “\(title(of: folder))”. ⌘S saves the PDF there too.", seconds: 6)
            }
            return filed > 0
        case .promises(let receivers):
            DropReader.receive(receivers) { [self] urls in
                acceptReceived(urls, into: folder)
            }
            return true
        case .images(let images):
            let stamp = PasteboardReader.timeFormatter.string(from: Date())
            var filed = 0
            do {
                for (offset, data) in images.enumerated() {
                    let name = images.count > 1 ? "Dropped image \(stamp) (\(offset + 1))" : "Dropped image \(stamp)"
                    try Library.addImage(data, named: name, into: folder)
                    filed += 1
                }
            } catch {
                ShotStore.shared.flash(error.localizedDescription, seconds: 8, warning: true)
            }
            didFile(filed, into: folder)
            return filed > 0
        }
    }

    /// Files dropped on a folder: library items move (or copy), PDFs,
    /// screenshots and folders from elsewhere are copied in, anything else is
    /// skipped. Returns how many were filed.
    @discardableResult
    func accept(_ urls: [URL], into folder: URL, copy: Bool = false) -> Int {
        var filed = 0
        var skipped = 0
        do {
            for url in urls {
                if Library.contains(url, root: root) {
                    if copy {
                        try Library.copyIn(url, into: folder)
                    } else {
                        let moved = try Library.move(url, into: folder)
                        ShotStore.shared.noteMoved(from: url, to: moved)
                    }
                    filed += 1
                } else if Library.isImportable(url) {
                    let copy = try Library.copyIn(url, into: folder)
                    // A row dragged from the list: the filed file is now its own.
                    ShotStore.shared.noteFiled(dragged: url, at: copy)
                    filed += 1
                } else {
                    skipped += 1
                }
            }
        } catch {
            refresh()
            ShotStore.shared.flash(error.localizedDescription, seconds: 8, warning: true)
            return filed
        }
        didFile(filed, into: folder)
        if filed == 0 && skipped > 0 {
            ShotStore.shared.flash("Only screenshots, PDFs and folders can be filed here")
        }
        return filed
    }

    /// Promised files have arrived in a temporary folder: move them in.
    private func acceptReceived(_ urls: [URL], into folder: URL) {
        var filed = 0
        do {
            for url in urls where Library.isImportable(url) {
                try Library.move(url, into: folder)
                filed += 1
            }
        } catch {
            ShotStore.shared.flash(error.localizedDescription, seconds: 8, warning: true)
        }
        didFile(filed, into: folder)
        if filed == 0 { ShotStore.shared.flash("Nothing arrived from that drag") }
    }

    /// The sidebar opens this folder after the next reload, so what was just
    /// filed is in view.
    private(set) var pendingExpand: String?

    func expandHandled() { pendingExpand = nil }

    private func didFile(_ count: Int, into folder: URL) {
        if count > 0 { pendingExpand = folder.path }
        refresh()
    }

    private func title(of folder: URL) -> String {
        folder.standardizedFileURL.path == root.standardizedFileURL.path ? "Library" : folder.lastPathComponent
    }

    /// Screenshots (and the screenshots directly inside folders) from the
    /// library, added to the end of the list.
    func addToBatch(_ urls: [URL]) {
        let usable = urls.filter { ImageLoading.isImageFile($0) || ImageLoading.isFolder($0) }
        guard !usable.isEmpty else {
            ShotStore.shared.flash("No screenshots there to add")
            return
        }
        ShotStore.shared.add(usable.map { ShotInput.file($0) })
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// Puts the PDF on the clipboard as a file, ready to paste into a chat.
    func copy(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        ShotStore.shared.ignoreClipboardChange()
        ShotStore.shared.flash("Copied “\(url.lastPathComponent)”: paste it into Claude or Codex")
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            refresh()
            ShotStore.shared.flash(error.localizedDescription, seconds: 8, warning: true)
        }
    }
}
