import AppKit
import Quartz
import ShotPDFCore
import SwiftUI

/// One thing that can be done to the sidebar's selection. The right-click
/// menu and the action panel under the tree are both built from
/// `LibraryStore.actions(for:)`, so they always offer the same things.
struct LibraryAction: Identifiable {
    enum Kind: String {
        case addToList, open, quickLook, copyPDF, openText, reveal, rename, move, trash
        case newFolder, chooseRoot
    }

    let kind: Kind
    /// The menu's wording.
    let title: String
    /// The panel's button, when the menu's wording is too long for one.
    var short: String?
    var help: String?
    var separatorBefore = false
    let run: () -> Void

    var id: String { kind.rawValue }
    var buttonTitle: String { short ?? title }
}

extension LibraryStore {
    /// The actions for these rows: none means the library itself.
    func actions(for nodes: [LibraryNode]) -> [LibraryAction] {
        let library = self
        guard let node = nodes.first else {
            return [
                LibraryAction(kind: .newFolder, title: "New Folder…") { library.newFolderParent = library.root },
                LibraryAction(kind: .reveal, title: "Show in Finder") { library.reveal(library.root) },
                LibraryAction(kind: .chooseRoot, title: "Choose Library Folder…", separatorBefore: true) { library.chooseRoot() },
            ]
        }
        let urls = nodes.map(\.url)
        let url = node.url
        var list: [LibraryAction] = []

        if nodes.count > 1 {
            let shots = nodes.filter { $0.kind == .image || $0.kind == .folder }.count
            if shots > 0 {
                list.append(LibraryAction(kind: .addToList, title: "Add \(shots) to the List", short: "Add to List",
                                          help: "Add these screenshots to the list on the right") { library.addToBatch(urls) })
            }
            let files = nodes.filter { !$0.isFolder }.map(\.url)
            if !files.isEmpty {
                list.append(LibraryAction(kind: .quickLook, title: "Quick Look", help: "A quick look (Space)") { QuickLook.shared.toggle(files) })
            }
            list.append(LibraryAction(kind: .reveal, title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) })
            list.append(LibraryAction(kind: .move, title: "Move to…", help: "Move into another folder of the library") { library.chooseFolderAndMove(urls) })
            list.append(LibraryAction(kind: .trash, title: "Move \(nodes.count) Items to Trash", short: "Move to Trash",
                                      help: "Recoverable from the Trash (⌘⌫)", separatorBefore: true) { library.trash(urls) })
            return list
        }

        switch node.kind {
        case .folder:
            let hasShots = !ImageLoading.imageFiles(inFolder: url).isEmpty
            if hasShots {
                list.append(LibraryAction(kind: .addToList, title: "Add Its Screenshots to the List", short: "Add to List",
                                          help: "Add this folder's screenshots to the list, in name order") { library.addToBatch([url]) })
            }
            list.append(LibraryAction(kind: .newFolder, title: "New Folder Inside…", short: "New Folder…",
                                      separatorBefore: hasShots) { library.newFolderParent = url })
            list.append(LibraryAction(kind: .rename, title: "Rename…") { library.renameTarget = node })
            list.append(LibraryAction(kind: .reveal, title: "Show in Finder") { library.reveal(url) })
            list.append(LibraryAction(kind: .move, title: "Move to…", help: "Move into another folder of the library") { library.chooseFolderAndMove([url]) })
            list.append(LibraryAction(kind: .trash, title: "Move to Trash", help: "Recoverable from the Trash (⌘⌫)",
                                      separatorBefore: true) { library.trash([url]) })
        case .pdf:
            list.append(LibraryAction(kind: .open, title: "Open", help: "Open in Preview (Return or ⌘↓)") { library.open(url) })
            list.append(LibraryAction(kind: .quickLook, title: "Quick Look", help: "A quick look (Space)") { QuickLook.shared.toggle([url]) })
            list.append(LibraryAction(kind: .copyPDF, title: "Copy PDF", help: "Copy the PDF as a file, then paste it into Claude or Codex") { library.copy(url) })
            if node.hasText {
                list.append(LibraryAction(kind: .openText, title: "Open Text File", short: "Open Text",
                                          help: "Open the .md file of the recognised text") { library.open(Library.sidecar(of: url)) })
            }
            list.append(LibraryAction(kind: .reveal, title: "Show in Finder") { library.reveal(url) })
            list.append(LibraryAction(kind: .rename, title: "Rename…", help: "Renames the PDF and its text file",
                                      separatorBefore: true) { library.renameTarget = node })
            list.append(LibraryAction(kind: .move, title: "Move to…", help: "Move into another folder of the library") { library.chooseFolderAndMove([url]) })
            list.append(LibraryAction(kind: .trash, title: "Move to Trash", help: "Recoverable from the Trash (⌘⌫)") { library.trash([url]) })
        case .image:
            list.append(LibraryAction(kind: .addToList, title: "Add to the List", short: "Add to List",
                                      help: "Add this screenshot to the list on the right") { library.addToBatch([url]) })
            list.append(LibraryAction(kind: .open, title: "Open", help: "Open in Preview (Return or ⌘↓)") { library.open(url) })
            list.append(LibraryAction(kind: .quickLook, title: "Quick Look", help: "A quick look (Space)") { QuickLook.shared.toggle([url]) })
            list.append(LibraryAction(kind: .reveal, title: "Show in Finder") { library.reveal(url) })
            list.append(LibraryAction(kind: .rename, title: "Rename…", separatorBefore: true) { library.renameTarget = node })
            list.append(LibraryAction(kind: .move, title: "Move to…", help: "Move into another folder of the library") { library.chooseFolderAndMove([url]) })
            list.append(LibraryAction(kind: .trash, title: "Move to Trash", help: "Recoverable from the Trash (⌘⌫)") { library.trash([url]) })
        }
        return list
    }

    /// "Move to…": a folder picker that starts in the library and only takes
    /// folders inside it.
    func chooseFolderAndMove(_ urls: [URL]) {
        let panel = NSOpenPanel()
        panel.title = "Move to Folder"
        panel.prompt = "Move Here"
        panel.message = "Choose a folder in the library."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = root
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let target = folder.standardizedFileURL.path
        guard target == root.standardizedFileURL.path || Library.contains(folder, root: root) else {
            ShotStore.shared.flash("Choose a folder inside the library (\(root.lastPathComponent))", seconds: 6)
            return
        }
        let moving = urls.filter { $0.deletingLastPathComponent().standardizedFileURL.path != target }
        guard !moving.isEmpty else {
            ShotStore.shared.flash("Already in “\(folder.lastPathComponent)”")
            return
        }
        let moved = accept(moving, into: folder)
        if moved > 0 {
            ShotStore.shared.flash("Moved \(moved) item\(moved == 1 ? "" : "s") to “\(folder.lastPathComponent)”")
        }
    }
}

/// The sidebar's selection, with its actions as buttons: what a right-click
/// offers, without the right-click.
@MainActor
struct SelectionPanel: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let nodes = library.selectedNodes
        if !nodes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    icon(for: nodes)
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(for: nodes))
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .accessibilityIdentifier("panel-title")
                        Text(detail(for: nodes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(library.actions(for: nodes)) { action in
                        Button(role: action.kind == .trash ? .destructive : nil) {
                            action.run()
                        } label: {
                            Text(action.buttonTitle)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .help(action.help ?? action.title)
                        .accessibilityIdentifier("panel-\(action.kind.rawValue)")
                    }
                }
                .controlSize(.small)
            }
            .padding(10)
            .overlay(alignment: .top) { Divider() }
        }
    }

    @ViewBuilder private func icon(for nodes: [LibraryNode]) -> some View {
        if nodes.count == 1, nodes[0].kind == .pdf {
            Image(nsImage: PDFIcon.image(side: 30))
        } else {
            Image(systemName: nodes.count > 1 ? "square.stack" : (nodes[0].isFolder ? "folder" : "photo"))
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Color.accentColor)
        }
    }

    private func title(for nodes: [LibraryNode]) -> String {
        nodes.count == 1 ? nodes[0].url.lastPathComponent : "\(nodes.count) items selected"
    }

    private func detail(for nodes: [LibraryNode]) -> String {
        guard nodes.count == 1, let node = nodes.first else {
            let pdfs = nodes.filter { $0.kind == .pdf }.count
            let shots = nodes.filter { $0.kind == .image }.count
            let folders = nodes.filter(\.isFolder).count
            return [pdfs > 0 ? "\(pdfs) PDF\(pdfs == 1 ? "" : "s")" : nil,
                    shots > 0 ? "\(shots) screenshot\(shots == 1 ? "" : "s")" : nil,
                    folders > 0 ? "\(folders) folder\(folders == 1 ? "" : "s")" : nil]
                .compactMap { $0 }
                .joined(separator: " · ")
        }
        if node.isFolder {
            let count = node.children?.count ?? 0
            return "Folder · \(count) item\(count == 1 ? "" : "s") · ⌘S saves here"
        }
        let details = library.details(for: node)
        let size = ByteCountFormatter.string(fromByteCount: Int64(details.byteCount), countStyle: .file)
        switch node.kind {
        case .pdf:
            var parts = ["PDF"]
            if let pages = details.pageCount { parts.append("\(pages) page\(pages == 1 ? "" : "s")") }
            parts.append(size)
            parts.append(node.hasText ? "has a text file (.md)" : "no text file")
            return parts.joined(separator: " · ")
        default:
            var parts = ["Screenshot"]
            if let width = details.pixelWidth, let height = details.pixelHeight { parts.append("\(width) × \(height) px") }
            parts.append(size)
            return parts.joined(separator: " · ")
        }
    }
}

/// The app's PDF icon: a red page marked "PDF", so a PDF never looks like a
/// screenshot. On a selected (accent-coloured) row it is drawn white.
@MainActor
enum PDFIcon {
    private static var cache: [String: NSImage] = [:]

    static func image(side: CGFloat, emphasized: Bool = false) -> NSImage {
        let key = "\(side)-\(emphasized)"
        if let hit = cache[key] { return hit }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            PDFIcon.draw(in: rect, emphasized: emphasized)
            return true
        }
        cache[key] = image
        return image
    }

    nonisolated private static func draw(in rect: NSRect, emphasized: Bool) {
        let side = min(rect.width, rect.height)
        let page = NSRect(x: rect.midX - side * 0.38, y: rect.midY - side * 0.47, width: side * 0.76, height: side * 0.94)
        let fold = side * 0.24
        let red = NSColor.systemRed
        let shape = NSBezierPath()
        shape.move(to: NSPoint(x: page.minX, y: page.minY))
        shape.line(to: NSPoint(x: page.maxX, y: page.minY))
        shape.line(to: NSPoint(x: page.maxX, y: page.maxY - fold))
        shape.line(to: NSPoint(x: page.maxX - fold, y: page.maxY))
        shape.line(to: NSPoint(x: page.minX, y: page.maxY))
        shape.close()
        shape.lineJoinStyle = .round
        (emphasized ? NSColor.white : red).setFill()
        shape.fill()

        let corner = NSBezierPath()
        corner.move(to: NSPoint(x: page.maxX - fold, y: page.maxY))
        corner.line(to: NSPoint(x: page.maxX - fold, y: page.maxY - fold))
        corner.line(to: NSPoint(x: page.maxX, y: page.maxY - fold))
        corner.close()
        (emphasized ? red.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.45)).setFill()
        corner.fill()

        let text = NSAttributedString(string: "PDF", attributes: [
            .font: NSFont.systemFont(ofSize: side * 0.31, weight: .heavy),
            .foregroundColor: emphasized ? red : NSColor.white,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: page.midX - size.width / 2, y: page.minY + page.height * 0.12))
    }
}

/// Quick Look (Space), as in Finder.
final class QuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLook()
    private var urls: [URL] = []

    /// Shows the files, or closes the panel when it is already up.
    @MainActor
    func toggle(_ urls: [URL]) {
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }
        self.urls = urls
        panel.makeKeyAndOrderFront(nil)
        panel.dataSource = self
        panel.reloadData()
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        urls[index] as NSURL
    }
}
