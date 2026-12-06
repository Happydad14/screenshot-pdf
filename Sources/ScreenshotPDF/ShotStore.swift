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
}

struct SavedPDF {
    let url: URL
    let textURL: URL?
    let pageCount: Int
    let byteCount: Int
    /// How many screenshots went into the PDF, and how many the list held.
    let screenshotCount: Int
    let listCount: Int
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
        didSet { NSApp?.dockTile.badgeLabel = shots.isEmpty ? nil : "\(shots.count)" }
    }
    @Published var selection = Set<Shot.ID>()
    /// A drag is hovering over the list (lights up the empty state).
    @Published var dropTargeted = false
    @Published var progress: WorkProgress?
    @Published var lastSaved: SavedPDF?
    @Published var notice: String?
    /// The PDF's name as typed (or suggested); the folder and date are added
    /// around it (see `LibraryStore.fileName(for:)`).
    @Published var batchName = ""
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

    private var keyMonitor: Any?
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
        return scope.isPartial ? "Save \(scope.indices.count) Selected" : "Save PDF"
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
            shots.insert(contentsOf: fresh, at: position)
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
        if let path = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            if ImageLoading.isFolder(url) { return url }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
    }

    // MARK: Editing

    func remove(_ ids: Set<Shot.ID>) {
        guard !ids.isEmpty else { return }
        shots.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }

    func rename(_ id: Shot.ID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = shots.firstIndex(where: { $0.id == id }) else { return }
        shots[index].name = clean
    }

    func move(from offsets: IndexSet, to destination: Int) {
        shots.move(fromOffsets: offsets, toOffset: destination)
    }

    func clear() {
        shots.removeAll()
        selection.removeAll()
        lastSaved = nil
        batchName = ""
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

    /// While on, every image copied anywhere (⌃⇧⌘4 copies a screenshot) is
    /// added, without switching back to this window.
    private func startCollecting() {
        lastChangeCount = NSPasteboard.general.changeCount
        collectActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Collecting copied screenshots")
        collectTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in
            Task { @MainActor in ShotStore.shared.pollClipboard() }
        }
    }

    private func stopCollecting() {
        collectTimer?.invalidate()
        collectTimer = nil
        if let activity = collectActivity {
            ProcessInfo.processInfo.endActivity(activity)
            collectActivity = nil
        }
    }

    private func pollClipboard() {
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
        let library = LibraryStore.shared
        let folder = library.saveFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            flash("Can’t use the folder “\(folder.lastPathComponent)”: \(error.localizedDescription)", seconds: 8)
            return
        }
        let url = Library.uniqueURL(base: library.fileName(for: batchName), ext: "pdf", in: folder, alsoFree: ["md"])
        compose(to: url)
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

    private func compose(to url: URL) {
        let sources = shotsToSave.map { SourceImage(name: $0.name, data: $0.data) }
        let listCount = shots.count
        var options = ComposeOptions()
        options.title = url.deletingPathExtension().lastPathComponent
        options.recognizeText = recognizeText
        options.split = splitOptions
        options.quality = quality
        let writeText = recognizeText && saveTextFile
        let count = sources.count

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
                }
                let saved = SavedPDF(url: url, textURL: textURL, pageCount: result.pageCount,
                                     byteCount: result.byteCount, screenshotCount: count,
                                     listCount: listCount)
                await MainActor.run {
                    ShotStore.shared.progress = nil
                    ShotStore.shared.lastSaved = saved
                    LibraryStore.shared.refresh()
                }
            } catch {
                await MainActor.run {
                    ShotStore.shared.progress = nil
                    ShotStore.shared.flash("Couldn’t save: \(error.localizedDescription)", seconds: 8)
                }
            }
        }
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

    func flash(_ message: String, seconds: Double = 4) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { ShotStore.shared.notice = nil }
        }
    }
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
                append(data, name: name, to: &results)
            case .file(let url):
                let files = ImageLoading.isFolder(url) ? ImageLoading.imageFiles(inFolder: url) : [url]
                for file in files {
                    guard let data = try? Data(contentsOf: file) else {
                        results.unreadable += 1
                        continue
                    }
                    append(data, name: file.lastPathComponent, to: &results)
                }
            }
        }
        return results
    }

    private static func append(_ data: Data, name: String, to results: inout Results) {
        guard let prepared = ImageLoading.prepare(data) else {
            results.unreadable += 1
            return
        }
        results.shots.append(Shot(name: name, data: prepared.data,
                                  pixelWidth: prepared.pixelWidth, pixelHeight: prepared.pixelHeight,
                                  thumbnail: NSImage(cgImage: prepared.thumbnail, size: .zero),
                                  digest: prepared.digest))
    }
}
