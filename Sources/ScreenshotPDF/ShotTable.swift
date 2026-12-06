import AppKit
import Combine
import ShotPDFCore
import SwiftUI

/// The list of screenshots, drawn by AppKit's NSTableView: rows reorder by
/// drag, take drops (files, folders, a screenshot's floating thumbnail,
/// images from a browser) and drag out as image files, onto a library folder,
/// into Finder or into a chat. SwiftUI's List can't do the last part.
struct ShotTable: NSViewRepresentable {
    let store: ShotStore
    var onPreview: (Shot.ID) -> Void
    var onRename: (Shot.ID) -> Void

    func makeCoordinator() -> ShotTableController {
        ShotTableController(store: store)
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.onPreview = onPreview
        context.coordinator.onRename = onRename
        return context.coordinator.makeView()
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.onPreview = onPreview
        context.coordinator.onRename = onRename
    }
}

@MainActor
final class ShotTableController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    let store: ShotStore
    var onPreview: (Shot.ID) -> Void = { _ in }
    var onRename: (Shot.ID) -> Void = { _ in }
    private(set) var table: ShotTableView!
    /// The rows as last drawn (the store's list may already be newer).
    private var shots: [Shot] = []
    private var subscriptions = Set<AnyCancellable>()
    private var applyingSelection = false
    private var draggedRows = IndexSet()

    init(store: ShotStore) {
        self.store = store
        super.init()
    }

    func makeView() -> NSScrollView {
        let table = ShotTableView()
        table.controller = self
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shot"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.rowHeight = store.compactRows ? ShotCell.compactHeight : ShotCell.regularHeight
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked(_:))
        table.registerForDraggedTypes(DropReader.types)
        // Within the app: reorder here, or copy onto a library folder. To
        // Finder or a chat: a copy of the image file.
        table.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        table.setAccessibilityIdentifier("batch-table")
        self.table = table
        store.listView = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        reload()
        // @Published announces changes before they land; read them on the
        // next turn of the run loop.
        store.$shots
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
            .store(in: &subscriptions)
        store.$splitTall
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
            .store(in: &subscriptions)
        store.$selection
            .receive(on: RunLoop.main)
            .sink { [weak self] ids in MainActor.assumeIsolated { self?.show(selection: ids) } }
            .store(in: &subscriptions)
        store.$savedIn
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
            .store(in: &subscriptions)
        store.$compactRows
            .receive(on: RunLoop.main)
            .sink { [weak self] compact in
                MainActor.assumeIsolated {
                    self?.table.rowHeight = compact ? ShotCell.compactHeight : ShotCell.regularHeight
                    self?.reload()
                }
            }
            .store(in: &subscriptions)
        return scroll
    }

    func reload() {
        guard let table else { return }
        shots = store.shots
        applyingSelection = true
        table.reloadData()
        selectRows(for: store.selection)
        applyingSelection = false
    }

    private func selectRows(for ids: Set<Shot.ID>) {
        let rows = IndexSet(shots.indices.filter { ids.contains(shots[$0].id) })
        if rows != table.selectedRowIndexes {
            table.selectRowIndexes(rows, byExtendingSelection: false)
        }
    }

    private func show(selection ids: Set<Shot.ID>) {
        guard !applyingSelection, table != nil else { return }
        applyingSelection = true
        selectRows(for: ids)
        applyingSelection = false
    }

    private func ids(of rows: IndexSet) -> [Shot.ID] {
        rows.compactMap { $0 < shots.count ? shots[$0].id : nil }
    }

    /// The rows a menu or key acts on: the clicked row, or the selection when
    /// the clicked row is part of it.
    private func targetIDs() -> [Shot.ID] {
        let row = table.clickedRow
        if row >= 0, !table.selectedRowIndexes.contains(row) { return ids(of: IndexSet(integer: row)) }
        return ids(of: table.selectedRowIndexes)
    }

    // MARK: Rows

    func numberOfRows(in tableView: NSTableView) -> Int {
        shots.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < shots.count else { return nil }
        let shot = shots[row]
        let cell = (tableView.makeView(withIdentifier: ShotCell.identifier, owner: nil) as? ShotCell) ?? ShotCell()
        let store = self.store
        cell.show(number: row + 1, shot: shot, pages: store.pageCount(for: shot), savedIn: store.savedIn[shot.id],
                  compact: store.compactRows) {
            store.remove([shot.id])
        }
        return cell
    }

    /// The selection decides what Save takes, so it stays in the accent
    /// colour when the keyboard is elsewhere (the name field, the sidebar).
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SolidSelectionRowView()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !applyingSelection else { return }
        let selected = Set(ids(of: table.selectedRowIndexes))
        if store.selection != selected { store.selection = selected }
    }

    @objc func doubleClicked(_ sender: Any?) {
        let row = table.clickedRow
        guard row >= 0, row < shots.count else { return }
        onPreview(shots[row].id)
    }

    func previewSelection() {
        let selected = ids(of: table.selectedRowIndexes)
        if selected.count == 1, let id = selected.first { onPreview(id) }
    }

    func removeSelection() {
        let selected = Set(ids(of: table.selectedRowIndexes))
        if !selected.isEmpty { store.remove(selected) }
    }

    /// Return renames, as in Finder.
    func renameSelection() {
        let selected = ids(of: table.selectedRowIndexes)
        if selected.count == 1, let id = selected.first { onRename(id) }
    }

    /// Esc: back to "nothing selected", so Save takes the whole list.
    func clearSelection() -> Bool {
        guard !table.selectedRowIndexes.isEmpty else { return false }
        table.deselectAll(nil)
        return true
    }

    // MARK: Dragging out

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row < shots.count, let url = store.dragFile(for: shots[row]) else { return nil }
        return url as NSURL
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        draggedRows = rowIndexes
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        draggedRows = IndexSet()
    }

    // MARK: Dropping in

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if dropOperation == .on {
            tableView.setDropRow(row, dropOperation: .above)
        }
        if (info.draggingSource as? NSTableView) === tableView {
            return .move
        }
        let operation: NSDragOperation = DropReader.canRead(info.draggingPasteboard) ? .copy : []
        dropHover(operation != [])
        let note = "\(operation.rawValue) from \(info.draggingSource == nil ? "another app" : "this app")"
        if note != lastValidation {
            lastValidation = note
            dragLog.notice("list validate: \(note, privacy: .public)")
        }
        return operation
    }

    private var lastValidation = ""

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        dropHover(false)
        lastValidation = ""
        if (info.draggingSource as? NSTableView) === tableView {
            guard !draggedRows.isEmpty else { return false }
            dragLog.notice("list reorder: \(self.draggedRows.count) row(s)")
            store.move(from: draggedRows, to: row)
            return true
        }
        let what = DropReader.describe(info.draggingPasteboard)
        let accepted = store.acceptDrop(info.draggingPasteboard, at: row)
        dragLog.notice("list drop: \(what, privacy: .public) → \(accepted ? "accepted" : "refused", privacy: .public)")
        return accepted
    }

    func dropHover(_ hovering: Bool) {
        if store.dropTargeted != hovering { store.dropTargeted = hovering }
    }

    // MARK: Right-click menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let store = self.store
        let targets = targetIDs()
        guard !targets.isEmpty else {
            menu.addItem(action("Paste Screenshots") { store.pasteFromClipboard() })
            menu.addItem(action("Add Files…") { store.chooseFiles() })
            return
        }
        if targets.count == 1, let id = targets.first {
            menu.addItem(action("Preview") { [weak self] in self?.onPreview(id) })
            menu.addItem(action("Rename…") { [weak self] in self?.onRename(id) })
            menu.addItem(.separator())
            menu.addItem(action("Remove") { store.remove([id]) })
        } else {
            menu.addItem(action("Remove \(targets.count) Screenshots") { store.remove(Set(targets)) })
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
}

final class ShotTableView: NSTableView {
    weak var controller: ShotTableController?

    private static let tableHandlesExit = NSTableView.instancesRespond(
        to: #selector(NSDraggingDestination.draggingExited(_:)))

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if Self.tableHandlesExit { super.draggingExited(sender) }
        controller?.dropHover(false)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty {
            switch event.keyCode {
            case 51, 117: // Delete, Forward Delete
                controller?.removeSelection()
                return
            case 49: // Space: a closer look, as in Finder
                controller?.previewSelection()
                return
            case 36, 76: // Return, Enter
                controller?.renameSelection()
                return
            case 53: // Esc
                if controller?.clearSelection() == true { return }
            default:
                break
            }
        }
        super.keyDown(with: event)
    }
}

final class ShotCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("ShotCell")
    /// Row heights: with a thumbnail you can read, or small, for long lists.
    static let regularHeight: CGFloat = 96
    static let compactHeight: CGFloat = 44

    private var thumbnailWidth: NSLayoutConstraint!
    private var thumbnailHeight: NSLayoutConstraint!

    private let number = NSTextField(labelWithString: "")
    private let thumbnail = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let removeButton = NSButton()
    private var onRemove: () -> Void = {}

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        for view in [number, thumbnail, name, detail, removeButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        textField = name
        number.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        number.textColor = .secondaryLabelColor
        number.alignment = .right
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.wantsLayer = true
        thumbnail.layer?.cornerRadius = 4
        thumbnail.layer?.borderWidth = 1
        thumbnail.layer?.borderColor = NSColor.separatorColor.cgColor
        thumbnail.layer?.masksToBounds = true
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        removeButton.isBordered = false
        removeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
        removeButton.contentTintColor = .secondaryLabelColor
        removeButton.target = self
        removeButton.action = #selector(removeClicked(_:))
        removeButton.toolTip = "Remove from the list"
        thumbnailWidth = thumbnail.widthAnchor.constraint(equalToConstant: 132)
        thumbnailHeight = thumbnail.heightAnchor.constraint(equalToConstant: 84)
        NSLayoutConstraint.activate([
            number.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            number.widthAnchor.constraint(equalToConstant: 30),
            number.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: number.trailingAnchor, constant: 12),
            thumbnail.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbnailWidth,
            thumbnailHeight,
            name.leadingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: 14),
            name.bottomAnchor.constraint(equalTo: centerYAnchor, constant: -1),
            name.trailingAnchor.constraint(lessThanOrEqualTo: removeButton.leadingAnchor, constant: -10),
            detail.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            detail.topAnchor.constraint(equalTo: centerYAnchor, constant: 2),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: removeButton.leadingAnchor, constant: -10),
            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 22),
            removeButton.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func show(number index: Int, shot: Shot, pages: Int, savedIn: String?, compact: Bool, onRemove: @escaping () -> Void) {
        thumbnailWidth.constant = compact ? 54 : 132
        thumbnailHeight.constant = compact ? 34 : 84
        number.stringValue = "\(index)"
        thumbnail.image = shot.thumbnail
        thumbnail.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        name.stringValue = shot.name
        var text = "\(shot.pixelWidth) × \(shot.pixelHeight) px · "
            + ByteCountFormatter.string(fromByteCount: Int64(shot.data.count), countStyle: .file)
        if pages > 1 { text += " · splits into \(pages) pages" }
        if let savedIn { text += " · ✓ in “\(savedIn)”" }
        detail.stringValue = text
        self.onRemove = onRemove
        toolTip = "\(shot.name): drag to reorder, onto a library folder to file it, or into a chat."
            + (savedIn.map { "\nAlready saved in “\($0)”." } ?? "")
    }

    @objc private func removeClicked(_ sender: Any?) {
        onRemove()
    }
}
