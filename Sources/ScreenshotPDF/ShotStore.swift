import AppKit
import ShotPDFCore
import SwiftUI
import UniformTypeIdentifiers

struct Shot: Identifiable {
    let id = UUID()
    var name: String
    let data: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let thumbnail: NSImage
    let digest: String
    /// The file it was added from, if it came from one.
    var sourceURL: URL?
}

struct SavedPDF {
    let url: URL
    let textURL: URL?
    let pageCount: Int
    let byteCount: Int
    /// How many screenshots went into the PDF, and how many the list held.
    let screenshotCount: Int
    let listCount: Int
    /// The rows that went into it.
    let shotIDs: Set<Shot.ID>
    /// Where its screenshots were kept (`Used Screenshots/<name>`), if they were.
    let usedFolder: URL?
    /// It was saved over the PDF being redone, not as a new file.
    var replaced = false
}

/// A PDF being redone: its kept screenshots are back on the list, and Save
/// writes over the PDF instead of making a new file.
struct Rebuild: Equatable {
    let pdf: URL
    /// The folder of its kept screenshots, replaced along with it.
    let usedFolder: URL?
}

struct WorkProgress {
    var done: Int
    var total: Int
    var label: String
}

@MainActor
final class ShotStore: ObservableObject {
    static let shared = ShotStore()

    @Published var shots: [Shot] = [] {
        didSet {
            NSApp?.dockTile.badgeLabel = shots.isEmpty ? nil : "\(shots.count)"
            scheduleSessionSave()
        }
    }
    /// The PDF each row was last saved into (its file name).
    @Published private(set) var savedIn: [Shot.ID: String] = [:] {
        didSet { scheduleSessionSave() }
    }
    @Published var selection = Set<Shot.ID>()
    /// A drag is hovering over the list (lights up the empty state).
    @Published var dropTargeted = false
    @Published var progress: WorkProgress?
    @Published var lastSaved: SavedPDF?
    @Published var notice: String?
    /// The notice reports a problem (drawn in orange).
    @Published var noticeIsWarning = false
    /// The PDF's name as typed (or suggested); the folder and date are added
    /// around it (see `LibraryStore.fileName(for:)`).
    @Published var batchName = "" {
        didSet { scheduleSessionSave() }
    }
    @Published var suggesting = false
    @Published var collecting = false {
        didSet {
            if collecting { startCollecting() } else { stopCollecting() }
        }
    }

    // Options, remembered between launches.
    @Published var recognizeText = ShotStore.bool("recognizeText", default: true) {
        didSet { UserDefaults.standard.set(recognizeText, forKey: "recognizeText") }
    }
    @Published var saveTextFile = ShotStore.bool("saveTextFile", default: true) {
        didSet { UserDefaults.standard.set(saveTextFile, forKey: "saveTextFile") }
    }
    @Published var splitTall = ShotStore.bool("splitTall", default: true) {
        didSet { UserDefaults.standard.set(splitTall, forKey: "splitTall") }
    }
    @Published var quality = ImageQuality(rawValue: UserDefaults.standard.string(forKey: "quality") ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "quality") }
    }
    /// Small rows, for long lists.
    @Published var compactRows = ShotStore.bool("compactRows", default: false) {
        didSet { UserDefaults.standard.set(compactRows, forKey: "compactRows") }
    }
    /// Collect also takes screenshots that macOS saves as files (⌘⇧3, ⌘⇧4,
    /// ⌘⇧5), not only copied ones.
    @Published var collectSavedScreenshots = ShotStore.bool("collectSavedScreenshots", default: true) {
        didSet {
            UserDefaults.standard.set(collectSavedScreenshots, forKey: "collectSavedScreenshots")
            if collecting { startWatchingScreenshots() }
        }
    }
    /// Set while a PDF is being redone from its kept screenshots.
    @Published private(set) var rebuild: Rebuild? {
        didSet { scheduleSessionSave() }
    }

    private var keyMonitor: Any?
    private var screenshotWatch: ScreenshotWatch?
    private var collectTicks = 0
    private var collectTimer: Timer?
    private var collectActivity: NSObjectProtocol?
    private var lastChangeCount = 0
    private var noticeTask: Task<Void, Never>?
    /// The list's view, set by `ShotTable`: its window is the main window.
    weak var listView: NSView?

    nonisolated private static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }

    var splitOptions: SplitOptions { SplitOptions(enabled: splitTall) }

    var pageCount: Int {
        shots.reduce(0) { $0 + pageCount(for: $1) }
    }

    func pageCount(for shot: Shot) -> Int {
        PageSplitter.pageCount(width: shot.pixelWidth, height: shot.pixelHeight, options: splitOptions)
    }

    // MARK: What a save takes

    /// The selected rows, or the whole list when none (or all) are selected.
    var saveScope: BatchSelection.Scope {
        BatchSelection.scope(of: shots.map(\.id), selected: selection)
    }

    /// The screenshots Save and Save As put in the PDF, in list order.
    var shotsToSave: [Shot] {
        saveScope.indices.map { shots[$0] }
    }

    /// "8 screenshots", or "3 of 8 screenshots" when only some are selected.
    var saveCountLabel: String {
        BatchSelection.countLabel(saving: saveScope.indices.count, of: shots.count)
    }

    var saveButtonTitle: String {
        let scope = saveScope
        if activeRebuild != nil {
            return scope.isPartial ? "Replace with \(scope.indices.count) Selected" : "Replace PDF"
        }
        return scope.isPartial ? "Save \(scope.indices.count) Selected" : "Save PDF"
    }

    // MARK: Redoing a PDF

    /// The redo in progress, while its PDF is still there to replace.
    var activeRebuild: Rebuild? {
        guard let rebuild, FileManager.default.fileExists(atPath: rebuild.pdf.path) else { return nil }
        return rebuild
    }

    /// Puts a PDF's kept screenshots back on the list, in page order and
    /// under the names they had, so they can be added to, cut or reordered
    /// and saved over the same PDF.
    func beginRebuild(pdf: URL, usedFolder: URL) {
        let files = ImageLoading.imageFiles(inFolder: usedFolder)
        guard !files.isEmpty else {
            flash("No screenshots are kept for “\(pdf.lastPathComponent)”", seconds: 8, warning: true)
            return
        }
        if !shots.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Replace the list with the screenshots of “\(pdf.lastPathComponent)”?"
            alert.informativeText = "The \(shots.count) screenshot\(shots.count == 1 ? "" : "s") on the list now "
                + "\(shots.count == 1 ? "comes" : "come") off it (⌘Z brings \(shots.count == 1 ? "it" : "them") back). "
                + "Saving then replaces the PDF instead of making a new one."
            alert.addButton(withTitle: "Replace List")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Task.detached(priority: .userInitiated) {
            let record = UsedShots.record(in: usedFolder)
            var loaded = ShotLoader.load(files.map { ShotInput.file($0) }).shots
            for index in loaded.indices {
                let file = loaded[index].sourceURL?.lastPathComponent
                if let name = record?.shots.first(where: { $0.file == file })?.name { loaded[index].name = name }
            }
            let restored = loaded
            await MainActor.run { ShotStore.shared.finishRebuild(restored, pdf: pdf, usedFolder: usedFolder) }
        }
    }

    private func finishRebuild(_ loaded: [Shot], pdf: URL, usedFolder: URL) {
        guard !loaded.isEmpty else { return }
        lastSaved = nil
        undoable("Redo “\(pdf.deletingPathExtension().lastPathComponent)”") {
            shots = loaded
            selection = []
            rebuild = Rebuild(pdf: pdf, usedFolder: usedFolder)
        }
        flash("Add, remove or reorder, then Replace PDF (⌘S) writes over “\(pdf.lastPathComponent)”", seconds: 8)
    }

    /// "Save as New Instead": the list stays, but Save makes a new file.
    func cancelRebuild() {
        guard rebuild != nil else { return }
        undoable("Save as New") { rebuild = nil }
    }

    func clearSelection() {
        if !selection.isEmpty { selection = [] }
    }

    // MARK: Undo

    /// ⌘Z for the list: adding, removing, reordering, renaming and clearing.
    /// A screenshot that was only ever copied exists nowhere else, so taking
    /// one off the list must be reversible.
    let undoManager = UndoManager()

    private struct ListState {
        let shots: [Shot]
        let selection: Set<Shot.ID>
        let batchName: String
        let rebuild: Rebuild?
    }

    private func undoable(_ name: String, _ change: () -> Void) {
        let before = ListState(shots: shots, selection: selection, batchName: batchName, rebuild: rebuild)
        change()
        registerUndo(name, restoring: before)
    }

    private func registerUndo(_ name: String, restoring state: ListState) {
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                let current = ListState(shots: store.shots, selection: store.selection, batchName: store.batchName,
                                        rebuild: store.rebuild)
                store.shots = state.shots
                store.selection = state.selection
                store.batchName = state.batchName
                store.rebuild = state.rebuild
                store.registerUndo(name, restoring: current)
            }
        }
        undoManager.setActionName(name)
    }

    var undoTitle: String { undoManager.canUndo ? undoManager.undoMenuItemTitle : "Undo" }
    var redoTitle: String { undoManager.canRedo ? undoManager.redoMenuItemTitle : "Redo" }

    /// Edit ▸ Undo. In a text field it undoes the typing, as usual.
    func undo() {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            text.undoManager?.undo()
        } else if undoManager.canUndo {
            undoManager.undo()
        } else {
            NSSound.beep()
        }
    }

    func redo() {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            text.undoManager?.redo()
        } else if undoManager.canRedo {
            undoManager.redo()
        } else {
            NSSound.beep()
        }
    }

    // MARK: The list between launches

    /// False until the last session has been read back, so an early change
    /// can't overwrite it.
    private var sessionReady = false
    private var sessionWork: DispatchWorkItem?
    private static let sessionQueue = DispatchQueue(label: "Screenshot PDF session", qos: .utility)

    nonisolated static var sessionFolder: URL {
        if let path = UserDefaults.standard.string(forKey: "sessionPath") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return SessionStore.defaultFolder()
    }

    private func scheduleSessionSave() {
        guard sessionReady else { return }
        sessionWork?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated { ShotStore.shared.saveSession() }
        }
        sessionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Writes the list to the session folder (Application Support), so it is
    /// there again at the next launch. `wait` is for quitting.
    func saveSession(wait: Bool = false) {
        guard sessionReady else { return }
        sessionWork?.cancel()
        sessionWork = nil
        var bytes: [String: Data] = [:]
        var entries: [SessionFile.Entry] = []
        for shot in shots {
            let entry = SessionFile.Entry(digest: shot.digest,
                                          ext: ImageLoading.fileExtension(for: shot.data) ?? "png",
                                          name: shot.name,
                                          source: shot.sourceURL?.path,
                                          savedIn: savedIn[shot.id])
            entries.append(entry)
            bytes[entry.fileName] = shot.data
        }
        let session = SessionFile(batchName: batchName, entries: entries,
                                  rebuildingPDF: rebuild?.pdf.path, rebuildingFrom: rebuild?.usedFolder?.path)
        let folder = Self.sessionFolder
        let images = bytes
        if wait {
            Self.sessionQueue.sync { Self.writeSession(session, images: images, to: folder) }
        } else {
            Self.sessionQueue.async { Self.writeSession(session, images: images, to: folder) }
        }
    }

    nonisolated private static func writeSession(_ session: SessionFile, images: [String: Data], to folder: URL) {
        do {
            try SessionStore.write(session, data: { images[$0.fileName] }, to: folder)
        } catch {
            // The list stays in memory; the next change tries again.
        }
    }

    /// At launch: puts back the list as it was when the app last ran.
    func restoreSession() {
        let folder = Self.sessionFolder
        Task.detached(priority: .userInitiated) {
            var restored: [RestoredShot] = []
            var name = ""
            var redo: Rebuild?
            if let session = SessionStore.read(from: folder) {
                name = session.batchName
                if let pdf = session.rebuildingPDF {
                    redo = Rebuild(pdf: URL(fileURLWithPath: pdf),
                                   usedFolder: session.rebuildingFrom.map { URL(fileURLWithPath: $0, isDirectory: true) })
                }
                for entry in session.entries {
                    guard let data = SessionStore.data(for: entry, in: folder),
                          let prepared = ImageLoading.prepare(data) else { continue }
                    let shot = Shot(name: entry.name, data: prepared.data,
                                    pixelWidth: prepared.pixelWidth, pixelHeight: prepared.pixelHeight,
                                    thumbnail: NSImage(cgImage: prepared.thumbnail, size: .zero),
                                    digest: entry.digest,
                                    sourceURL: entry.source.map { URL(fileURLWithPath: $0) })
                    restored.append(RestoredShot(shot: shot, savedIn: entry.savedIn))
                }
            }
            let shots = restored
            let batchName = name
            let rebuild = redo
            await MainActor.run { ShotStore.shared.finishRestore(shots, batchName: batchName, rebuild: rebuild) }
        }
    }

    private func finishRestore(_ restored: [RestoredShot], batchName name: String, rebuild redo: Rebuild?) {
        var known = Set(shots.map(\.digest))
        var fresh: [Shot] = []
        var saved = savedIn
        for item in restored where !known.contains(item.shot.digest) {
            known.insert(item.shot.digest)
            fresh.append(item.shot)
            if let pdf = item.savedIn { saved[item.shot.id] = pdf }
        }
        if !fresh.isEmpty {
            shots.insert(contentsOf: fresh, at: 0)
            savedIn = saved
        }
        if batchName.isEmpty { batchName = name }
        if rebuild == nil, !fresh.isEmpty { rebuild = redo }
        sessionReady = true
        saveSession()
    }

    // MARK: Adding

    func add(_ inputs: [ShotInput], at index: Int? = nil) {
        guard !inputs.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let results = ShotLoader.load(inputs)
            await MainActor.run { ShotStore.shared.insert(results, at: index) }
        }
    }

    private func insert(_ results: ShotLoader.Results, at index: Int?) {
        var known = Set(shots.map(\.digest))
        var fresh: [Shot] = []
        var duplicates = 0
        for shot in results.shots {
            if known.contains(shot.digest) {
                duplicates += 1
            } else {
                known.insert(shot.digest)
                fresh.append(shot)
            }
        }
        if !fresh.isEmpty {
            let wasEmpty = shots.isEmpty
            let position = min(max(index ?? shots.count, 0), shots.count)
            undoable(fresh.count == 1 ? "Add Screenshot" : "Add \(fresh.count) Screenshots") {
                shots.insert(contentsOf: fresh, at: position)
            }
            if wasEmpty && batchName.isEmpty { suggestName(automatic: true) }
        }
        var notes: [String] = []
        if duplicates > 0 { notes.append("Skipped \(duplicates) already in the list") }
        if results.unreadable > 0 { notes.append("\(results.unreadable) item\(results.unreadable == 1 ? " wasn’t an image" : "s weren’t images")") }
        if !notes.isEmpty { flash(notes.joined(separator: " · ")) }
    }

    /// Something dropped on the list at `index`: image files or folders of
    /// them (Finder, the library sidebar), promised files (the floating
    /// thumbnail after a screenshot, Photos) or image bytes (a browser).
    func acceptDrop(_ pasteboard: NSPasteboard, at index: Int?) -> Bool {
        guard let content = DropReader.content(of: pasteboard) else { return false }
        switch content {
        case .files(let urls):
            let usable = urls.filter(PasteboardReader.isUsable)
            guard !usable.isEmpty else {
                flash("Only screenshots (images) or folders of them can be added; PDFs can’t")
                return false
            }
            add(usable.map { ShotInput.file($0) }, at: index)
        case .promises(let receivers):
            DropReader.receive(receivers) { urls in
                if urls.isEmpty {
                    ShotStore.shared.flash("Nothing arrived from that drag")
                } else {
                    ShotStore.shared.add(urls.map { ShotInput.file($0) }, at: index)
                }
            }
        case .images(let images):
            let stamp = PasteboardReader.timeFormatter.string(from: Date())
            let inputs = images.enumerated().map { offset, data in
                ShotInput.data(data, name: images.count > 1 ? "Dropped \(stamp) (\(offset + 1))" : "Dropped \(stamp)")
            }
            add(inputs, at: index)
        }
        return true
    }

    /// A file holding the screenshot, named after it, for dragging it out of
    /// the list: onto a library folder, into Finder or into a chat.
    func dragFile(for shot: Shot) -> URL? {
        let folder = DropReader.dragFolder.appendingPathComponent(shot.id.uuidString, isDirectory: true)
        var base = Library.sanitize(Library.imageBaseName(shot.name))
        if base.isEmpty { base = "Screenshot" }
        let url = folder.appendingPathComponent(base).appendingPathExtension(ImageLoading.fileExtension(for: shot.data) ?? "png")
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) { return url }
        do {
            try? fileManager.removeItem(at: folder) // a copy under an earlier name
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try shot.data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    /// A row dragged onto a library folder was filed there as `file`. That
    /// file is now the screenshot's own: when the row goes into a PDF, the
    /// file moves to Used Screenshots rather than staying behind as a copy.
    func noteFiled(dragged: URL, at file: URL) {
        let folder = dragged.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().lastPathComponent == DropReader.dragFolder.lastPathComponent,
              let id = UUID(uuidString: folder.lastPathComponent),
              let index = shots.firstIndex(where: { $0.id == id }) else { return }
        shots[index].sourceURL = file
    }

    /// A file or folder was moved or renamed in the library: rows that were
    /// added from it (or from inside it) follow it.
    func noteMoved(from old: URL, to new: URL) {
        let oldPath = old.standardizedFileURL.path
        let newPath = new.standardizedFileURL.path
        guard oldPath != newPath else { return }
        var updated = shots
        var changed = false
        for index in updated.indices {
            guard let path = updated[index].sourceURL?.standardizedFileURL.path else { continue }
            if path == oldPath {
                updated[index].sourceURL = new
                changed = true
            } else if path.hasPrefix(oldPath + "/") {
                updated[index].sourceURL = URL(fileURLWithPath: newPath + path.dropFirst(oldPath.count))
                changed = true
            }
        }
        if changed { shots = updated }
    }

    @discardableResult
    func pasteFromClipboard(label: String = "Pasted") -> Bool {
        let inputs = PasteboardReader.inputs(from: .general, label: label)
        guard !inputs.isEmpty else {
            flash("No image on the clipboard")
            return false
        }
        add(inputs)
        return true
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Add Screenshots"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .folder]
        panel.directoryURL = Self.screenshotFolder()
        if panel.runModal() == .OK {
            add(panel.urls.map { ShotInput.file($0) })
        }
    }

    /// Where macOS saves screenshots (Screenshot app → Options → Save to),
    /// falling back to the Desktop.
    static func screenshotFolder() -> URL {
        // For the tests: a folder of their own instead of the real one.
        if let path = UserDefaults.standard.string(forKey: "screenshotFolderPath") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        if let path = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            if ImageLoading.isFolder(url) { return url }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
    }

    /// What macOS starts screenshot names with ("Screenshot", unless changed
    /// with `defaults write com.apple.screencapture name`).
    static func screenshotPrefix() -> String {
        UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "name") ?? "Screenshot"
    }

    // MARK: Editing

    func remove(_ ids: Set<Shot.ID>) {
        let count = shots.filter { ids.contains($0.id) }.count
        guard count > 0 else { return }
        undoable(count == 1 ? "Remove Screenshot" : "Remove \(count) Screenshots") {
            shots.removeAll { ids.contains($0.id) }
            selection.subtract(ids)
        }
    }

    func rename(_ id: Shot.ID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = shots.firstIndex(where: { $0.id == id }),
              shots[index].name != clean else { return }
        undoable("Rename Screenshot") {
            shots[index].name = clean
        }
    }

    func move(from offsets: IndexSet, to destination: Int) {
        undoable("Reorder") {
            shots.move(fromOffsets: offsets, toOffset: destination)
        }
    }

    func clear() {
        lastSaved = nil
        guard !shots.isEmpty || !batchName.isEmpty || rebuild != nil else { return }
        undoable("Clear the List") {
            shots.removeAll()
            selection.removeAll()
            batchName = ""
            rebuild = nil
        }
    }

    // MARK: Naming

    /// Fills the name from the first screenshot's largest real words (usually
    /// the page or company heading), read on device: the first selected row
    /// when rows are selected, else the first row. Automatic suggestions
    /// never overwrite a name you typed.
    func suggestName(automatic: Bool = false) {
        guard !suggesting else { return }
        let chosen = shots.filter { selection.contains($0.id) }
        let candidates = (chosen.isEmpty ? shots : chosen).prefix(3).map(\.data)
        guard !candidates.isEmpty else { return }
        suggesting = true
        Task.detached(priority: .userInitiated) {
            var suggestion: String?
            for data in candidates {
                suggestion = NameSuggester.suggest(forImageData: data)
                if suggestion != nil { break }
            }
            let found = suggestion
            await MainActor.run {
                let store = ShotStore.shared
                store.suggesting = false
                if let found {
                    if !automatic || store.batchName.isEmpty { store.batchName = found }
                } else if !automatic {
                    store.flash("No clear title in the first screenshots; type a name")
                }
            }
        }
    }

    // MARK: ⌘V

    /// ⌘V adds screenshots whenever the clipboard holds images, and otherwise
    /// behaves normally (text fields, the Save dialog's name field). Esc
    /// acknowledges the "Saved …" bar while the main window is key.
    func installPasteKey() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Local monitors run on the main thread.
            let handled = MainActor.assumeIsolated {
                ShotStore.shared.handlePasteKey(event) || ShotStore.shared.handleEscapeKey(event)
            }
            return handled ? nil : event
        }
    }

    private func handleEscapeKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard event.keyCode == 53, flags.isEmpty, lastSaved != nil,
              NSApp.modalWindow == nil,
              let window = listView?.window, window.isKeyWindow, window.attachedSheet == nil
        else { return false }
        dismissSaved()
        return true
    }

    /// The "Saved …" bar's ✕ (or Esc). The PDF stays where it was saved.
    func dismissSaved() {
        lastSaved = nil
    }

    private func handlePasteKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command,
              event.charactersIgnoringModifiers?.lowercased() == "v",
              NSApp.modalWindow == nil,
              !(NSApp.keyWindow is NSPanel),
              PasteboardReader.hasImages(.general)
        else { return false }
        pasteFromClipboard()
        return true
    }

    // MARK: Collect

    /// While on, every screenshot taken (⌘⇧3, ⌘⇧4, ⌘⇧5: macOS saves a file,
    /// which is picked up from its screenshot folder) and every image copied
    /// anywhere (⌃⇧⌘4 copies a screenshot) is added, without switching back
    /// to this window.
    private func startCollecting() {
        startWatchingScreenshots()
        lastChangeCount = NSPasteboard.general.changeCount
        collectActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Collecting copied screenshots")
        collectTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in
            Task { @MainActor in ShotStore.shared.pollClipboard() }
        }
    }

    /// Screenshots already in the folder are left alone; only ones taken
    /// from now on are added.
    private func startWatchingScreenshots() {
        screenshotWatch = collectSavedScreenshots
            ? ScreenshotWatch(folder: Self.screenshotFolder(), namePrefix: Self.screenshotPrefix())
            : nil
    }

    private func pollScreenshotFolder() {
        guard collecting, var watch = screenshotWatch else { return }
        let fresh = watch.poll()
        screenshotWatch = watch
        if !fresh.isEmpty { add(fresh.map { ShotInput.file($0) }) }
    }

    private func stopCollecting() {
        screenshotWatch = nil
        collectTimer?.invalidate()
        collectTimer = nil
        if let activity = collectActivity {
            ProcessInfo.processInfo.endActivity(activity)
            collectActivity = nil
        }
    }

    private func pollClipboard() {
        // The folder is looked at about once a second.
        collectTicks += 1
        if collectTicks % 3 == 0 { pollScreenshotFolder() }
        let pasteboard = NSPasteboard.general
        guard collecting, pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        guard PasteboardReader.hasImages(pasteboard) else { return }
        add(PasteboardReader.inputs(from: pasteboard, label: "Copied"))
    }

    // MARK: Saving

    /// ⌘S: straight into the folder selected in the library sidebar, named
    /// from the name field. Never overwrites: a clash becomes "Name 2".
    func save() {
        guard !shots.isEmpty, progress == nil else { return }
        if let redo = activeRebuild {
            // Redoing a PDF: write over it, and replace its kept screenshots.
            compose(to: redo.pdf, replacing: redo)
            return
        }
        let library = LibraryStore.shared
        let folder = library.saveFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            flash("Can’t use the folder “\(folder.lastPathComponent)”: \(error.localizedDescription)", seconds: 10, warning: true)
            return
        }
        compose(to: library.plannedURL(for: batchName))
    }

    /// ⇧⌘S: anywhere, through the standard Save dialog.
    func saveAs() {
        guard !shots.isEmpty, progress == nil else { return }
        let panel = NSSavePanel()
        panel.title = "Save PDF As"
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = LibraryStore.shared.fileName(for: batchName) + ".pdf"
        panel.directoryURL = LibraryStore.shared.saveFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        compose(to: url)
    }

    private func compose(to url: URL, replacing redo: Rebuild? = nil) {
        let saving = shotsToSave
        let sources = saving.map { SourceImage(name: $0.name, data: $0.data) }
        let listCount = shots.count
        let ids = Set(saving.map(\.id))
        // The screenshots that go into the PDF are kept in "Used Screenshots"
        // with a record of it. One filed in the library moves there; the
        // rest (copied, pasted, or files from elsewhere) are written there.
        let libraryRoot = LibraryStore.shared.root
        let keepUsed = LibraryStore.shared.keepUsed
        let usedSources: [UsedSource] = !keepUsed ? [] : saving.map { shot in
            var filed: URL?
            if let source = shot.sourceURL, Library.contains(source, root: libraryRoot),
               !UsedShots.isInside(source, library: libraryRoot),
               FileManager.default.fileExists(atPath: source.path) {
                filed = source
            }
            return UsedSource(name: shot.name, data: shot.data, digest: shot.digest, libraryFile: filed)
        }
        var options = ComposeOptions()
        options.title = url.deletingPathExtension().lastPathComponent
        options.recognizeText = recognizeText
        options.split = splitOptions
        options.quality = quality
        let writeText = recognizeText && saveTextFile
        let count = sources.count
        let oldBatch = redo?.usedFolder
        let replacing = redo != nil

        progress = WorkProgress(done: 0, total: count, label: recognizeText ? "Reading text" : "Compressing")
        lastSaved = nil
        Task.detached(priority: .userInitiated) { [options] in
            do {
                let result = try PDFComposer.compose(sources, to: url, options: options) { done, _ in
                    Task { @MainActor in ShotStore.shared.progress?.done = done }
                }
                var textURL: URL?
                if writeText, let markdown = result.markdown {
                    let mdURL = url.deletingPathExtension().appendingPathExtension("md")
                    try markdown.write(to: mdURL, atomically: true, encoding: .utf8)
                    textURL = mdURL
                } else if replacing {
                    // The old text file would describe the PDF as it was.
                    let stale = Library.sidecar(of: url)
                    if FileManager.default.fileExists(atPath: stale.path) {
                        try? FileManager.default.trashItem(at: stale, resultingItemURL: nil)
                    }
                }
                var usedFolder: URL?
                var usedFailure: String?
                if keepUsed {
                    do {
                        let ranges = UsedShots.pageRanges(sourceCount: usedSources.count, pages: result.pages)
                        usedFolder = try UsedShots.store(usedSources, pages: ranges, for: url,
                                                         pageCount: result.pageCount, library: libraryRoot,
                                                         replacing: oldBatch).folder
                    } catch {
                        usedFailure = error.localizedDescription
                    }
                }
                let saved = SavedPDF(url: url, textURL: textURL, pageCount: result.pageCount,
                                     byteCount: result.byteCount, screenshotCount: count,
                                     listCount: listCount, shotIDs: ids, usedFolder: usedFolder,
                                     replaced: replacing)
                let problem = usedFailure
                await MainActor.run { ShotStore.shared.didSave(saved, usedProblem: problem) }
            } catch {
                await MainActor.run {
                    ShotStore.shared.progress = nil
                    ShotStore.shared.flash("Couldn’t save: \(error.localizedDescription)", seconds: 10, warning: true)
                }
            }
        }
    }

    private func didSave(_ saved: SavedPDF, usedProblem: String?) {
        progress = nil
        lastSaved = saved
        // Still redoing: the next save replaces it again, with its new batch.
        if saved.replaced, rebuild != nil { rebuild = Rebuild(pdf: saved.url, usedFolder: saved.usedFolder) }
        var map = savedIn
        for id in saved.shotIDs { map[id] = saved.url.lastPathComponent }
        savedIn = map
        // Show it where it landed: its folder opens and its row is selected.
        let library = LibraryStore.shared
        library.refresh()
        library.show(saved.url)
        if let usedProblem {
            flash("Saved, but its screenshots couldn’t be kept: \(usedProblem)", seconds: 10, warning: true)
        }
    }

    /// True when every row on the list is in the PDF just saved.
    func savedCoversList(_ saved: SavedPDF) -> Bool {
        shots.allSatisfy { saved.shotIDs.contains($0.id) }
    }

    func revealSaved() {
        guard let saved = lastSaved else { return }
        NSWorkspace.shared.activateFileViewerSelecting([saved.url] + (saved.textURL.map { [$0] } ?? []))
    }

    func openSaved() {
        guard let saved = lastSaved else { return }
        NSWorkspace.shared.open(saved.url)
    }

    /// Puts the PDF on the clipboard as a file, ready to paste into a chat.
    func copySaved() {
        guard let saved = lastSaved else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([saved.url as NSURL])
        ignoreClipboardChange()
        flash("PDF copied: paste it into Claude or Codex")
    }

    /// Called after this app writes to the clipboard, so Collect doesn't
    /// treat that as something to add.
    func ignoreClipboardChange() {
        lastChangeCount = NSPasteboard.general.changeCount
    }

    func flash(_ message: String, seconds: Double = 4, warning: Bool = false) {
        notice = message
        noticeIsWarning = warning
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { ShotStore.shared.notice = nil }
        }
    }
}

/// A screenshot read back from the last session.
struct RestoredShot {
    let shot: Shot
    let savedIn: String?
}

/// Reads and decodes off the main thread.
enum ShotLoader {
    struct Results {
        var shots: [Shot] = []
        var unreadable = 0
    }

    static func load(_ inputs: [ShotInput]) -> Results {
        var results = Results()
        for input in inputs {
            switch input {
            case .data(let data, let name):
                append(data, name: name, source: nil, to: &results)
            case .file(let url):
                let files = ImageLoading.isFolder(url) ? ImageLoading.imageFiles(inFolder: url) : [url]
                for file in files {
                    guard let data = try? Data(contentsOf: file) else {
                        results.unreadable += 1
                        continue
                    }
                    append(data, name: file.lastPathComponent, source: file, to: &results)
                }
            }
        }
        return results
    }

    private static func append(_ data: Data, name: String, source: URL?, to results: inout Results) {
        guard let prepared = ImageLoading.prepare(data) else {
            results.unreadable += 1
            return
        }
        results.shots.append(Shot(name: name, data: prepared.data,
                                  pixelWidth: prepared.pixelWidth, pixelHeight: prepared.pixelHeight,
                                  thumbnail: NSImage(cgImage: prepared.thumbnail, size: .zero),
                                  digest: prepared.digest, sourceURL: source))
    }
}
