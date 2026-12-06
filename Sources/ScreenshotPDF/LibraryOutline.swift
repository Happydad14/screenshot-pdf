import AppKit
import Combine
import ShotPDFCore
import SwiftUI

/// The library tree, drawn by AppKit's NSOutlineView. SwiftUI's List does
/// not reliably take drops on its rows on macOS (a screenshot dragged onto a
/// folder bounced back), and filing by drag is what the sidebar is for.
struct LibraryOutline: NSViewRepresentable {
    let library: LibraryStore

    func makeCoordinator() -> LibraryOutlineController {
        LibraryOutlineController(library: library)
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.makeView()
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}

/// One row: the library root, a folder, a PDF or a screenshot. Rows are kept
/// per path across reloads, so open folders and the selection survive.
final class LibraryItem: NSObject {
    let id: String
    var url: URL
    /// Nil for the library root.
    var node: LibraryNode?
    var children: [LibraryItem] = []

    init(id: String, url: URL) {
        self.id = id
        self.url = url
    }

    var isRoot: Bool { node == nil }
    var isFolder: Bool { node?.isFolder ?? true }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? LibraryItem)?.id == id
    }

    override var hash: Int { id.hashValue }
}

@MainActor
final class LibraryOutlineController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let library: LibraryStore
    private(set) var outline: LibraryOutlineView!
    private var root: LibraryItem
    private var items: [String: LibraryItem] = [:]
    private var parents: [String: LibraryItem] = [:]
    private var subscriptions = Set<AnyCancellable>()
    /// True while the code (not the user) changes the outline's selection.
    private var applyingSelection = false
    /// A reload that waited for a drag to leave the outline.
    private var reloadPending = false
    /// True while a drag is over the outline. Reloading then throws away the
    /// row AppKit is about to drop on, and the drop bounces back, so a reload
    /// waits until the drag has dropped or left.
    var dragInside = false {
        didSet {
            guard !dragInside, oldValue else { return }
            if reloadPending {
                reloadPending = false
                reload()
            }
        }
    }

    init(library: LibraryStore) {
        self.library = library
        root = LibraryItem(id: library.rootID, url: library.root)
        super.init()
    }

    func makeView() -> NSScrollView {
        let outline = LibraryOutlineView()
        outline.controller = self
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.allowsMultipleSelection = true
        outline.allowsEmptySelection = true
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(doubleClicked(_:))
        outline.registerForDraggedTypes(DropReader.types)
        // Within the app: move (⌥ copies). To Finder or a chat: always a copy.
        outline.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        outline.setAccessibilityIdentifier("library-outline")
        self.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        reload()
        // @Published announces changes before they land; hop to the next turn
        // of the run loop to read the new values.
        library.$revision
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
            .store(in: &subscriptions)
        library.$selection
            .receive(on: RunLoop.main)
            .sink { [weak self] id in MainActor.assumeIsolated { self?.show(selection: id) } }
            .store(in: &subscriptions)
        return scroll
    }

    // MARK: Reloading

    func reload() {
        guard let outline else { return }
        if dragInside {
            if !reloadPending {
                dragLog.notice("sidebar reload held until the drag is over")
                waitForDragToEnd()
            }
            reloadPending = true
            return
        }
        let expanded = Set(allItems().filter { outline.isItemExpanded($0) }.map(\.id))
        let selected = selectedItems().map(\.id)
        if root.id != library.rootID {
            // A different library folder: start over.
            root = LibraryItem(id: library.rootID, url: library.root)
            items = [:]
        }
        var freshItems: [String: LibraryItem] = [root.id: root]
        var freshParents: [String: LibraryItem] = [:]
        func build(_ nodes: [LibraryNode], parent: LibraryItem) -> [LibraryItem] {
            nodes.map { node in
                let item = items[node.id] ?? LibraryItem(id: node.id, url: node.url)
                item.url = node.url
                item.node = node
                freshItems[node.id] = item
                freshParents[node.id] = parent
                item.children = build(node.children ?? [], parent: item)
                return item
            }
        }
        root.url = library.root
        root.children = build(library.nodes, parent: root)
        items = freshItems
        parents = freshParents

        applyingSelection = true
        outline.reloadData()
        outline.expandItem(root)
        // Parents before children, so each folder opens inside an open one.
        for id in expanded.sorted(by: { $0.count < $1.count }) {
            if let item = items[id], item.isFolder, !item.isRoot,
               let parent = parents[id], parent.isRoot || outline.isItemExpanded(parent) {
                outline.expandItem(item)
            }
        }
        if let id = library.pendingExpand {
            if let item = items[id] {
                reveal(item)
                outline.expandItem(item)
            }
            library.expandHandled()
        }
        select(ids: selected.isEmpty ? [library.selection].compactMap { $0 } : selected)
        applyingSelection = false
    }

    /// In case AppKit never says the drag ended: once the mouse button has
    /// been up for a second, it is over.
    private func waitForDragToEnd(releasedChecks: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.dragInside else { return }
                let released = NSEvent.pressedMouseButtons & 1 == 0
                if released && releasedChecks >= 1 {
                    self.dragInside = false
                } else {
                    self.waitForDragToEnd(releasedChecks: released ? releasedChecks + 1 : 0)
                }
            }
        }
    }

    private func allItems() -> [LibraryItem] {
        guard let outline else { return [] }
        return (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? LibraryItem }
    }

    func selectedItems() -> [LibraryItem] {
        guard let outline else { return [] }
        return outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? LibraryItem }
    }

    /// Opens the folders above `item` so its row can be shown.
    private func reveal(_ item: LibraryItem) {
        var chain: [LibraryItem] = []
        var current = parents[item.id]
        while let parent = current {
            chain.insert(parent, at: 0)
            current = parents[parent.id]
        }
        for parent in chain { outline.expandItem(parent) }
    }

    private func select(ids: [String]) {
        let wanted = ids.compactMap { items[$0] }
        for item in wanted { reveal(item) }
        let rows = IndexSet(wanted.map { outline.row(forItem: $0) }.filter { $0 >= 0 })
        if rows != outline.selectedRowIndexes {
            outline.selectRowIndexes(rows, byExtendingSelection: false)
        }
        if let first = rows.first { outline.scrollRowToVisible(first) }
    }

    /// The selection changed in the store (a new folder, a drop from the list).
    private func show(selection id: String?) {
        guard !applyingSelection, outline != nil else { return }
        let current = selectedItems().map(\.id)
        if let id {
            guard !current.contains(id) else { return }
            applyingSelection = true
            select(ids: [id])
            applyingSelection = false
        } else if !current.isEmpty {
            applyingSelection = true
            outline.deselectAll(nil)
            applyingSelection = false
        }
    }

    // MARK: Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item = item as? LibraryItem else { return 1 }
        return item.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let item = item as? LibraryItem else { return root }
        return item.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let item = item as? LibraryItem else { return false }
        return item.isFolder && !item.children.isEmpty
    }

    // MARK: Rows

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? LibraryItem else { return nil }
        let cell = (outlineView.makeView(withIdentifier: LibraryCell.identifier, owner: nil) as? LibraryCell) ?? LibraryCell()
        cell.show(item, rootPath: library.root.path)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !applyingSelection else { return }
        let primary = selectedItems().first?.id
        if library.selection != primary { library.selection = primary }
    }

    @objc func doubleClicked(_ sender: Any?) {
        let row = outline.clickedRow
        guard row >= 0, let item = outline.item(atRow: row) as? LibraryItem else { return }
        if item.isFolder {
            if outline.isItemExpanded(item) {
                outline.collapseItem(item)
            } else {
                outline.expandItem(item)
            }
        } else {
            library.open(item.url)
        }
    }

    // MARK: Dragging out (to a folder, the list, Finder, Claude or Codex)

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let item = item as? LibraryItem, !item.isRoot else { return nil }
        return item.url as NSURL
    }

    // MARK: Dropping in

    /// A drop always lands on a folder: the one under the pointer, the folder
    /// of the file under it, or the library itself.
    private func dropFolder(for item: LibraryItem?) -> LibraryItem {
        guard let item else { return root }
        if item.isFolder { return item }
        return parents[item.id] ?? root
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let folder = dropFolder(for: item as? LibraryItem)
        outlineView.setDropItem(folder, dropChildIndex: NSOutlineViewDropOnItemIndex)
        let operation = validation(info, folder: folder)
        let note = "\(folder.isRoot ? "library" : "folder") → \(operation.rawValue) from \(info.draggingSource == nil ? "another app" : "this app")"
        if note != lastValidation {
            lastValidation = note
            dragLog.notice("sidebar validate: \(note, privacy: .public)")
        }
        return operation
    }

    private var lastValidation = ""

    private func validation(_ info: NSDraggingInfo, folder: LibraryItem) -> NSDragOperation {
        let pasteboard = info.draggingPasteboard
        guard DropReader.canRead(pasteboard) else { return [] }
        let urls = PasteboardReader.fileURLs(on: pasteboard)
        guard !urls.isEmpty else { return .copy }
        let target = folder.url.standardizedFileURL.path
        let inLibrary = urls.filter { Library.contains($0, root: library.root) }
        if inLibrary.isEmpty {
            return urls.contains(where: Library.isImportable) ? .copy : []
        }
        let copy = !info.draggingSourceOperationMask.contains(.move)
        for url in inLibrary {
            let path = url.standardizedFileURL.path
            // A folder can't go inside itself.
            if ImageLoading.isFolder(url), target == path || target.hasPrefix(path + "/") { return [] }
        }
        // Already in this folder: nothing to move.
        if !copy, inLibrary.count == urls.count,
           inLibrary.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL.path == target }) {
            return []
        }
        return copy ? .copy : .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        let folder = dropFolder(for: item as? LibraryItem)
        lastValidation = ""
        let what = DropReader.describe(info.draggingPasteboard)
        let accepted = library.acceptDrop(info.draggingPasteboard,
                                          into: folder.url,
                                          copy: !info.draggingSourceOperationMask.contains(.move),
                                          fromBatch: info.draggingSource is ShotTableView)
        dragLog.notice("sidebar drop: \(what, privacy: .public) on \(folder.isRoot ? "library" : "folder", privacy: .public) → \(accepted ? "accepted" : "refused", privacy: .public)")
        return accepted
    }

    // MARK: Right-click menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let library = self.library
        let row = outline.clickedRow
        var targets: [LibraryItem] = [root]
        if row >= 0, let clicked = outline.item(atRow: row) as? LibraryItem {
            targets = outline.selectedRowIndexes.contains(row) ? selectedItems() : [clicked]
        }
        if targets.count > 1 { targets.removeAll(where: \.isRoot) }

        if targets.count > 1 {
            let urls = targets.map(\.url)
            let shots = targets.filter { $0.node?.kind == .image || $0.node?.kind == .folder }.count
            if shots > 0 {
                menu.addItem(action("Add \(shots) to the List") { library.addToBatch(urls) })
            }
            menu.addItem(action("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) })
            menu.addItem(.separator())
            menu.addItem(action("Move \(targets.count) Items to Trash") { library.trash(urls) })
            return
        }

        guard let item = targets.first else { return }
        let url = item.url
        guard let node = item.node else {
            menu.addItem(action("New Folder…") { library.newFolderParent = library.root })
            menu.addItem(action("Show in Finder") { library.reveal(library.root) })
            menu.addItem(.separator())
            menu.addItem(action("Choose Library Folder…") { library.chooseRoot() })
            return
        }
        switch node.kind {
        case .folder:
            if !ImageLoading.imageFiles(inFolder: url).isEmpty {
                menu.addItem(action("Add Its Screenshots to the List") { library.addToBatch([url]) })
                menu.addItem(.separator())
            }
            menu.addItem(action("New Folder Inside…") { library.newFolderParent = url })
            menu.addItem(action("Rename…") { library.renameTarget = node })
            menu.addItem(action("Show in Finder") { library.reveal(url) })
            menu.addItem(.separator())
            menu.addItem(action("Move to Trash") { library.trash([url]) })
        case .pdf:
            menu.addItem(action("Open") { library.open(url) })
            menu.addItem(action("Copy PDF") { library.copy(url) })
            if node.hasText {
                menu.addItem(action("Open Text File") { library.open(Library.sidecar(of: url)) })
            }
            menu.addItem(action("Show in Finder") { library.reveal(url) })
            menu.addItem(.separator())
            menu.addItem(action("Rename…") { library.renameTarget = node })
            menu.addItem(action("Move to Trash") { library.trash([url]) })
        case .image:
            menu.addItem(action("Add to the List") { library.addToBatch([url]) })
            menu.addItem(action("Open") { library.open(url) })
            menu.addItem(action("Show in Finder") { library.reveal(url) })
            menu.addItem(.separator())
            menu.addItem(action("Rename…") { library.renameTarget = node })
            menu.addItem(action("Move to Trash") { library.trash([url]) })
        }
    }

    private func action(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(runMenuItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = MenuAction(run)
        return item
    }

    @objc private func runMenuItem(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuAction)?.run()
    }

    /// ⌘⌫, as in Finder.
    func trashSelection() {
        let urls = selectedItems().filter { !$0.isRoot }.map(\.url)
        if !urls.isEmpty { library.trash(urls) }
    }
}

/// A menu item's action, carried in its `representedObject`.
final class MenuAction: NSObject {
    let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }
}

final class LibraryOutlineView: NSOutlineView {
    weak var controller: LibraryOutlineController?

    // Tracks a drag over the outline (see `dragInside`). NSOutlineView does
    // the dropping itself; each override only notes where the drag is and
    // hands on to it.

    private static func handles(_ selector: Selector) -> Bool {
        NSOutlineView.instancesRespond(to: selector)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        controller?.dragInside = true
        guard Self.handles(#selector(NSDraggingDestination.draggingEntered(_:))) else { return [] }
        return super.draggingEntered(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if Self.handles(#selector(NSDraggingDestination.draggingExited(_:))) { super.draggingExited(sender) }
        if controller?.dragInside == true { dragLog.notice("sidebar: the drag left") }
        controller?.dragInside = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard Self.handles(#selector(NSDraggingDestination.performDragOperation(_:))) else { return false }
        let done = super.performDragOperation(sender)
        if !done { dragLog.notice("sidebar perform: AppKit refused the drop") }
        return done
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if Self.handles(#selector(NSDraggingDestination.concludeDragOperation(_:))) { super.concludeDragOperation(sender) }
        controller?.dragInside = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        if Self.handles(#selector(NSDraggingDestination.draggingEnded(_:))) { super.draggingEnded(sender) }
        controller?.dragInside = false
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.keyCode == 51 { // ⌘⌫
            controller?.trashSelection()
            return
        }
        super.keyDown(with: event)
    }
}

final class LibraryCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("LibraryCell")

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let badge = NSImageView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        for view in [icon, label, badge] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        imageView = icon
        textField = label
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badge.image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "Has a text file")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .regular))
        badge.contentTintColor = .secondaryLabelColor
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: badge.leadingAnchor, constant: -4),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func show(_ item: LibraryItem, rootPath: String) {
        let symbol: String
        switch item.node?.kind {
        case nil: symbol = "books.vertical"
        case .folder?: symbol = "folder"
        case .pdf?: symbol = "doc.richtext"
        case .image?: symbol = "photo"
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        label.stringValue = item.isRoot ? "Library" : (item.node?.name ?? item.url.lastPathComponent)
        badge.isHidden = item.node?.hasText != true
        switch item.node?.kind {
        case nil:
            toolTip = "\(rootPath)\nDrop screenshots or PDFs here or on a folder to file them."
        case .folder?:
            toolTip = "Drop screenshots or PDFs here to file them. Select it, then ⌘S saves the PDF here."
        case .pdf?:
            toolTip = "\(item.url.lastPathComponent): drag into Claude or Codex, or onto a folder"
                + (item.node?.hasText == true ? "\nHas a text file (.md) for Codex" : "")
        case .image?:
            toolTip = "\(item.url.lastPathComponent): drag into the list to put it in a PDF, or onto a folder"
        }
    }
}
