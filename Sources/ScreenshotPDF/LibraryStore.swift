import AppKit
import ShotPDFCore
import SwiftUI
import UniformTypeIdentifiers

/// The library sidebar's state: a plain folder tree (by default
/// ~/Documents/Screenshot PDFs) holding the saved PDFs.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var root: URL
    @Published private(set) var nodes: [LibraryNode] = []
    /// The selected sidebar row (a path). Its folder, or a file's folder, is
    /// where ⌘S saves.
    @Published var selection: String?

    // Naming options, remembered between launches.
    @Published var prefixFolderName = LibraryStore.bool("prefixFolderName", default: true) {
        didSet { UserDefaults.standard.set(prefixFolderName, forKey: "prefixFolderName") }
    }
    @Published var addDate = LibraryStore.bool("addDate", default: true) {
        didSet { UserDefaults.standard.set(addDate, forKey: "addDate") }
    }

    // Prompts the sidebar shows; set from menus or context menus.
    @Published var newFolderParent: URL?
    @Published var renameTarget: LibraryNode?

    private var index: [String: LibraryNode] = [:]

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

    /// Where ⌘S saves: the selected folder, a selected file's folder, or the root.
    var saveFolder: URL {
        guard let selection, selection != rootID else { return root }
        if let node = index[selection] {
            return node.isFolder ? node.url : node.url.deletingLastPathComponent()
        }
        return root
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

    func refresh() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        nodes = Library.scan(root)
        var map: [String: LibraryNode] = [:]
        func walk(_ list: [LibraryNode]) {
            for node in list {
                map[node.id] = node
                if let children = node.children { walk(children) }
            }
        }
        walk(nodes)
        index = map
        if let selection, selection != rootID, map[selection] == nil { self.selection = nil }
    }

    func chooseRoot() {
        let panel = NSOpenPanel()
        panel.title = "Choose Library Folder"
        panel.prompt = "Use This Folder"
        panel.message = "Saved PDFs and their folders live here. Pick an existing folder or create a new one."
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
            let wasSelected = selection == node.id
            refresh()
            if wasSelected { selection = url.path }
        }
    }

    func trash(_ node: LibraryNode) {
        perform {
            try Library.trash(node.url)
            refresh()
            ShotStore.shared.flash("Moved “\(node.url.lastPathComponent)” to the Trash")
        }
    }

    /// Files dropped on a folder row: library items move, PDFs from
    /// elsewhere are copied in, anything else is ignored.
    func accept(_ urls: [URL], into folder: URL) {
        perform {
            var moved = 0
            for url in urls {
                if Library.contains(url, root: root) {
                    try Library.move(url, into: folder)
                    moved += 1
                } else if url.pathExtension.lowercased() == "pdf" {
                    try Library.copyIn(url, into: folder)
                    moved += 1
                }
            }
            refresh()
            if moved == 0 { ShotStore.shared.flash("Only PDFs and library folders can be filed here") }
        }
    }

    func accept(providers: [NSItemProvider], into folder: URL) {
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await provider.loadFileURL() { urls.append(url) }
            }
            accept(urls, into: folder)
        }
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
            ShotStore.shared.flash(error.localizedDescription, seconds: 6)
        }
    }
}
