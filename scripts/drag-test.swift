// Drives the running app with real mouse drags (synthetic events) and checks
// what lands on disk and in the list:
//   1. a screenshot from the list onto a library folder
//   2. a row of the list dragged to the end (reorder)
//   3. an image file (as Finder drags one) onto a folder
//   4. a promised file (as the floating thumbnail after a screenshot drags
//      one) onto the library itself
//   5. a screenshot from the library into the list
//   6. a screenshot from the library onto another folder (a move)
//   7. a promised file into the list
// and then, with clicks and keys:
//   8. one row selected: Save takes only that row (the PDF has one page)
//   9. the "Saved …" bar goes away with its ✕
//  10. a click on the list's empty space clears the selection: ⌘S saves it all
//  11. Esc dismisses the "Saved …" bar
//  12. double-clicking a PDF in the sidebar selects it and shows its actions
//      (and no longer opens Preview)
//  13. the panel's Quick Look button opens a Quick Look window; Space closes it
//  14. each PDF's screenshots are kept in Used Screenshots with a record of
//      it, and the PDF's panel leads to them and back
//  15. Delete removes a row and ⌘Z brings it back
//  17. Collect picks up a screenshot that macOS saves to its folder
//  18. the sidebar's search finds a PDF by a word on one of its pages
//  19. Compact makes the rows small, and back
//  20. Return renames a row; ⌘Z takes the rename back
//  21. Esc clears the list's selection
//  22. after saving one selected row, the Saved bar takes only that row off
//      the list; ⌘Z puts it back
//  23. Clear empties the list; ⌘Z brings it back
//  24. Redo PDF puts a PDF's screenshots back on the list and Save replaces
//      that PDF (no new file, one folder of kept screenshots); ⌘Z restores
//      the list
// and, run again as `drag-test --rows N OUT` after the app was quit and
// reopened:
//  16. the list still holds its N screenshots
// and, run as `drag-test --fits x OUT` with the app open on an empty library:
//   0. the window fits the screen and the sidebar says how to start
//
//   swiftc scripts/drag-test.swift -o build/drag-test
//   build/drag-test LIBRARY FIXTURES OUT
//     LIBRARY   the app's library folder, holding folders KKR and Vista
//     FIXTURES  holds 03-promise.png, 04-file.png and 05-promise.png
//     OUT       where a screenshot of the screen after each step goes
//
// smoke-test.sh runs it in CI with the app open on a test library and two
// screenshots in its list. Finding rows and posting events need the
// Accessibility permission; without it this prints SKIP and exits 0.
import AppKit
import ApplicationServices
import PDFKit
import UniformTypeIdentifiers

setvbuf(stdout, nil, _IOLBF, 0)

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    print("usage: drag-test LIBRARY FIXTURES OUT")
    exit(2)
}
let library = URL(fileURLWithPath: arguments[1], isDirectory: true)
let fixtures = URL(fileURLWithPath: arguments[2], isDirectory: true)
let out = URL(fileURLWithPath: arguments[3], isDirectory: true)
let bundleID = "io.github.happydad14.screenshot-pdf"

// MARK: Drag sources (stand-ins for Finder and the screenshot thumbnail)

/// Drags one file, either as a file URL (as Finder does) or as a promise
/// (as the floating screenshot thumbnail, Photos and Mail do).
final class SourceView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    enum Mode { case file, promise }

    let mode: Mode
    let title: String
    /// Files handed out in turn, as (name to write, contents from).
    var queue: [(name: String, source: URL)]
    private var current: (name: String, source: URL)?
    private var downEvent: NSEvent?

    init(mode: Mode, title: String, queue: [(name: String, source: URL)]) {
        self.mode = mode
        self.title = title
        self.queue = queue
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.35).cgColor
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 6, y: 6, width: 100, height: 18)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        print("  [\(title) source] mouse down")
        downEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent, !queue.isEmpty else { return }
        downEvent = nil
        let next = queue.removeFirst()
        current = next
        let writer: NSPasteboardWriting
        switch mode {
        case .file:
            writer = next.source as NSURL
        case .promise:
            writer = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
        }
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(bounds, contents: NSImage(contentsOf: next.source))
        beginDraggingSession(with: [item], event: down, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .generic] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        print("  [\(title) source] drag began")
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        print("  [\(title) source] drag ended, operation \(operation.rawValue) (0 = refused, bounced back)")
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        current?.name ?? "promised.png"
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        guard let source = current?.source else {
            completionHandler(CocoaError(.fileNoSuchFile))
            return
        }
        do {
            try FileManager.default.copyItem(at: source, to: url)
            print("  [\(title) source] wrote the promised file")
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let screenHeight = NSScreen.screens.first?.frame.height ?? 768
let window = NSWindow(contentRect: NSRect(x: (NSScreen.main?.frame.width ?? 1024) - 270, y: 30, width: 250, height: 110),
                      styleMask: [.titled], backing: .buffered, defer: false)
window.title = "drag-test sources"
window.level = .floating
let fileSource = SourceView(mode: .file, title: "file",
                            queue: [("04-file.png", fixtures.appendingPathComponent("04-file.png"))])
let promiseSource = SourceView(mode: .promise, title: "promise",
                               queue: [("promised-shot.png", fixtures.appendingPathComponent("03-promise.png")),
                                       ("promised-two.png", fixtures.appendingPathComponent("05-promise.png"))])
fileSource.frame = NSRect(x: 10, y: 10, width: 110, height: 90)
promiseSource.frame = NSRect(x: 130, y: 10, width: 110, height: 90)
window.contentView?.addSubview(fileSource)
window.contentView?.addSubview(promiseSource)
let rowsMode = arguments[1] == "--rows"
let fitsMode = arguments[1] == "--fits"
if !rowsMode && !fitsMode { window.orderFrontRegardless() }

// MARK: Accessibility helpers

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
    return value as? T
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute as String) ?? []
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let position: AXValue = attribute(element, kAXPositionAttribute as String),
          let size: AXValue = attribute(element, kAXSizeAttribute as String) else { return nil }
    var point = CGPoint.zero
    var extent = CGSize.zero
    AXValueGetValue(position, .cgPoint, &point)
    AXValueGetValue(size, .cgSize, &extent)
    return CGRect(origin: point, size: extent)
}

func find(_ element: AXUIElement, depth: Int = 0, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
    if match(element) { return element }
    guard depth < 40 else { return nil }
    for child in children(element) {
        if let found = find(child, depth: depth + 1, match) { return found }
    }
    return nil
}

func texts(in element: AXUIElement, depth: Int = 0) -> [String] {
    var result: [String] = []
    if (attribute(element, kAXRoleAttribute as String) as String?) == (kAXStaticTextRole as String),
       let value: String = attribute(element, kAXValueAttribute as String) {
        result.append(value)
    }
    guard depth < 10 else { return result }
    for child in children(element) { result += texts(in: child, depth: depth + 1) }
    return result
}

func dumpTree(_ element: AXUIElement, depth: Int = 0, limit: Int = 9) {
    guard depth < limit else { return }
    let role: String = attribute(element, kAXRoleAttribute as String) ?? "?"
    let identifier: String = attribute(element, "AXIdentifier") ?? ""
    let value: String = attribute(element, kAXValueAttribute as String) ?? ""
    print(String(repeating: "  ", count: depth) + "\(role) \(identifier) \(value.prefix(40))")
    for child in children(element) { dumpTree(child, depth: depth + 1, limit: limit) }
}

var appElement: AXUIElement!

func element(identifier: String) -> AXUIElement? {
    find(appElement) { (attribute($0, "AXIdentifier") as String?) == identifier }
}

func rows(of identifier: String) -> [AXUIElement] {
    guard let list = element(identifier: identifier) else { return [] }
    return attribute(list, kAXRowsAttribute as String) ?? []
}

func outlineRows(_ title: String) -> [AXUIElement] {
    rows(of: "library-outline").filter { texts(in: $0).contains(title) }
}

func outlineRow(_ title: String) -> AXUIElement? {
    outlineRows(title).first
}

/// The sidebar's label for a file: inside a folder, the "Folder - " the app
/// put in front of the name is left out.
func sidebarName(_ relative: String) -> String {
    let base = ((relative as NSString).lastPathComponent as NSString).deletingPathExtension
    let parent = ((relative as NSString).deletingLastPathComponent as NSString).lastPathComponent
    let prefix = parent + " - "
    if !parent.isEmpty, base.count > prefix.count, base.lowercased().hasPrefix(prefix.lowercased()) {
        return String(base.dropFirst(prefix.count))
    }
    return base
}

/// The names in the list, top to bottom (each row also shows its number and
/// its size in pixels).
func batchNames() -> [String] {
    rows(of: "batch-table").compactMap { row in
        texts(in: row).first { Int($0) == nil && !$0.contains(" px") }
    }
}

/// The first static text anywhere in the app that contains `fragment`.
func anyText(containing fragment: String) -> String? {
    var found: String?
    _ = find(appElement) { element in
        guard (attribute(element, kAXRoleAttribute as String) as String?) == (kAXStaticTextRole as String),
              let value: String = attribute(element, kAXValueAttribute as String),
              value.contains(fragment) else { return false }
        found = value
        return true
    }
    return found
}

func isSelected(_ row: AXUIElement) -> Bool {
    (attribute(row, kAXSelectedAttribute as String) as Bool?) ?? false
}

func windowCount() -> Int {
    (attribute(appElement, kAXWindowsAttribute as String) as [AXUIElement]?)?.count ?? 0
}

/// Every PDF in the test library, as paths relative to it.
func pdfs() -> Set<String> {
    var result = Set<String>()
    let enumerator = FileManager.default.enumerator(atPath: library.path)
    while let item = enumerator?.nextObject() as? String {
        if (item as NSString).pathExtension.lowercased() == "pdf" { result.insert(item) }
    }
    return result
}

func pageCount(_ relative: String) -> Int {
    PDFDocument(url: library.appendingPathComponent(relative))?.pageCount ?? 0
}

/// Everything an element says about itself, for controls whose label is
/// folded into the control (SwiftUI buttons).
func describe(_ element: AXUIElement) -> String {
    let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute]
    let own = names.compactMap { attribute(element, $0 as String) as String? }
    return (own + texts(in: element)).joined(separator: " | ")
}

/// A button, checkbox or toolbar item by its identifier, or else by its name.
func control(_ identifier: String, titled title: String) -> AXUIElement? {
    if let found = element(identifier: identifier) { return found }
    return find(appElement) { candidate in
        let role: String = attribute(candidate, kAXRoleAttribute as String) ?? ""
        guard role == (kAXButtonRole as String) || role == (kAXCheckBoxRole as String) else { return false }
        return (attribute(candidate, kAXTitleAttribute as String) as String?) == title
            || (attribute(candidate, kAXDescriptionAttribute as String) as String?) == title
    }
}

/// A button by what it says. AppKit buttons carry it as their title; the
/// buttons of SwiftUI's alerts and dialogs as a description or a text inside.
func button(titled title: String) -> AXUIElement? {
    find(appElement) { candidate in
        guard (attribute(candidate, kAXRoleAttribute as String) as String?) == (kAXButtonRole as String) else { return false }
        return (attribute(candidate, kAXTitleAttribute as String) as String?) == title
            || (attribute(candidate, kAXDescriptionAttribute as String) as String?) == title
            || texts(in: candidate, depth: 7).contains(title)
    }
}

/// A text field holding text that starts with `prefix` (an alert's field).
func textField(startingWith prefix: String) -> AXUIElement? {
    find(appElement) { candidate in
        (attribute(candidate, kAXRoleAttribute as String) as String?) == (kAXTextFieldRole as String)
            && ((attribute(candidate, kAXValueAttribute as String) as String?) ?? "").hasPrefix(prefix)
    }
}

/// What the Quick Look panel shows, as far as it says (its title bar names the file).
func quickLookSays() -> String {
    let windows: [AXUIElement] = attribute(appElement, kAXWindowsAttribute as String) ?? []
    let panel = windows.first { (attribute($0, kAXTitleAttribute as String) as String?) == "Quick Look" }
    return panel.map { texts(in: $0, depth: 2).joined(separator: " | ") } ?? ""
}

func windowTitles() -> [String] {
    let windows: [AXUIElement] = attribute(appElement, kAXWindowsAttribute as String) ?? []
    return windows.compactMap { attribute($0, kAXTitleAttribute as String) as String? }
}

/// Chooses an item of one of the app's menus (File, Library…).
func pressMenu(_ menu: String, _ item: String) -> Bool {
    guard let bar: AXUIElement = attribute(appElement, kAXMenuBarAttribute as String) else { return false }
    for barItem in children(bar) where (attribute(barItem, kAXTitleAttribute as String) as String?) == menu {
        for list in children(barItem) {
            for entry in children(list) where (attribute(entry, kAXTitleAttribute as String) as String?) == item {
                return AXUIElementPerformAction(entry, kAXPressAction as CFString) == .success
            }
        }
    }
    return false
}

func modified(_ relative: String) -> Date {
    let attributes = try? FileManager.default.attributesOfItem(atPath: library.appendingPathComponent(relative).path)
    return (attributes?[.modificationDate] as? Date) ?? .distantPast
}

// MARK: Keys

/// Types lower-case letters, digits and spaces into whatever has the
/// keyboard, as real key presses (US layout, as the CI runner has).
func typeText(_ text: String) {
    let codes: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40,
        "n": 45, "m": 46, " ": 49,
    ]
    for character in text.lowercased() {
        guard let code = codes[character] else { continue }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            // Say "no modifiers" outright: left alone, a letter typed after a
            // ⌘ shortcut can still carry ⌘ (and ⌘H hides the app).
            event?.flags = []
            event?.post(tap: .cghidEventTap)
            pause(0.03)
        }
    }
    pause(0.5)
}

func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        pause(0.08)
    }
    pause(0.4)
}

// MARK: Mouse

func post(_ type: CGEventType, _ point: CGPoint) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
    // Say "no modifiers" outright: left alone, a click made after a ⌘
    // shortcut can still carry ⌘, and a ⌘-click toggles the selection.
    event?.flags = []
    event?.post(tap: .cghidEventTap)
}

func pause(_ seconds: Double) {
    usleep(useconds_t(seconds * 1_000_000))
}

func click(_ point: CGPoint) {
    post(.mouseMoved, point)
    pause(0.1)
    post(.leftMouseDown, point)
    pause(0.08)
    post(.leftMouseUp, point)
    pause(0.4)
}

func doubleClick(_ point: CGPoint) {
    post(.mouseMoved, point)
    pause(0.1)
    for count in 1...2 {
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = []
            event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
            event?.post(tap: .cghidEventTap)
            pause(0.06)
        }
    }
    pause(0.6)
}

func drag(from start: CGPoint, to end: CGPoint) {
    print("  drag (\(Int(start.x)), \(Int(start.y))) → (\(Int(end.x)), \(Int(end.y)))")
    post(.mouseMoved, start)
    pause(0.2)
    post(.leftMouseDown, start)
    pause(0.25)
    let steps = 40
    for step in 1...steps {
        let t = CGFloat(step) / CGFloat(steps)
        post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
        pause(0.02)
    }
    // Linger so the target validates the drop.
    for _ in 0..<12 {
        post(.leftMouseDragged, end)
        pause(0.05)
    }
    post(.leftMouseUp, end)
    pause(1.0)
}

/// A point inside a list row that is plain row (not the thumbnail or the
/// remove button), where a drag picks the row up.
func grabPoint(_ rect: CGRect) -> CGPoint {
    CGPoint(x: rect.minX + rect.width * 0.7, y: rect.midY)
}

func center(_ rect: CGRect) -> CGPoint {
    CGPoint(x: rect.midX, y: rect.midY)
}

/// Screen point (top-left origin, as events use) of a source view's center.
func sourcePoint(_ view: NSView) -> CGPoint {
    DispatchQueue.main.sync {
        let rect = view.window!.convertToScreen(view.convert(view.bounds, to: nil))
        return CGPoint(x: rect.midX, y: screenHeight - rect.midY)
    }
}

/// Where to drop into the list: the empty space under its last row.
func listDropPoint() -> CGPoint? {
    guard let table = element(identifier: "batch-table"), let tableFrame = frame(table) else { return nil }
    let last = rows(of: "batch-table").compactMap(frame).max { $0.maxY < $1.maxY }
    let y = min((last?.maxY ?? tableFrame.minY) + 30, tableFrame.maxY - 10)
    return CGPoint(x: tableFrame.midX, y: y)
}

func waitFor(_ seconds: Double, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        pause(0.25)
    }
    return condition()
}

func exists(_ relative: String) -> Bool {
    FileManager.default.fileExists(atPath: library.appendingPathComponent(relative).path)
}

func images(in relative: String) -> [String] {
    let folder = library.appendingPathComponent(relative)
    return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        .filter { ["png", "jpeg", "jpg", "heic", "tiff"].contains(($0 as NSString).pathExtension.lowercased()) }
}

func snapshot(_ name: String) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", out.appendingPathComponent("drag-\(name).png").path]
    try? task.run()
    task.waitUntilExit()
}

func activateTarget(_ target: NSRunningApplication) {
    target.activate(options: [])
    pause(0.8)
    // A click on the list's empty space makes sure its window is key.
    if let point = listDropPoint() { click(point) }
}

func activateSources() {
    let titleBar: CGPoint = DispatchQueue.main.sync {
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        return CGPoint(x: window.frame.midX, y: screenHeight - window.frame.maxY + 8)
    }
    pause(0.4)
    // A click on its title bar, as a person would, makes it the key window.
    click(titleBar)
    pause(0.4)
}

// MARK: The steps

var failures = 0

func check(_ step: String, _ passed: Bool, _ detail: @autoclosure () -> String = "") {
    let extra = detail()
    print("\(passed ? "PASS" : "FAIL"): \(step)\(extra.isEmpty ? "" : " (\(extra))")")
    if !passed { failures += 1 }
    // File names without the colon (artifact uploads refuse it).
    snapshot(String(step.prefix { $0 != ":" && $0 != " " }))
}

func runSteps() -> Int32 {
    guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
        print("SKIP: this runner gives no Accessibility permission (needed to find rows and post mouse events)")
        return 0
    }
    guard let target = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
        print("FAIL: the app isn't running")
        return 1
    }
    appElement = AXUIElementCreateApplication(target.processIdentifier)
    guard waitFor(15, { rows(of: "batch-table").count >= 2 && outlineRow("KKR") != nil }) else {
        print("FAIL: couldn't find the list with two screenshots and the KKR folder. Accessibility tree:")
        dumpTree(appElement)
        return 1
    }

    // 1. List → folder
    activateTarget(target)
    if let row = rows(of: "batch-table").first.flatMap(frame), let kkr = outlineRow("KKR").flatMap(frame) {
        drag(from: grabPoint(row), to: center(kkr))
        check("1-list-to-folder: a screenshot dragged from the list onto KKR is filed there",
              waitFor(5) { !images(in: "KKR").isEmpty }, "KKR holds \(images(in: "KKR"))")
    } else {
        check("1-list-to-folder", false, "rows not found")
    }

    // 2. Reorder
    activateTarget(target)
    let before = batchNames()
    if before.count >= 2, let first = rows(of: "batch-table").first.flatMap(frame), let drop = listDropPoint() {
        drag(from: grabPoint(first), to: drop)
        check("2-reorder: dragging the first row below the last moves it to the end",
              waitFor(4) { batchNames().last == before.first }, "before \(before), after \(batchNames())")
    } else {
        check("2-reorder", false, "rows not found: \(before)")
    }

    // 3. File (as from Finder) → folder
    activateSources()
    if let vista = outlineRow("Vista").flatMap(frame) {
        drag(from: sourcePoint(fileSource), to: center(vista))
        check("3-file-to-folder: an image file dropped on Vista is copied in",
              waitFor(5) { exists("Vista/04-file.png") }
                  && FileManager.default.fileExists(atPath: fixtures.appendingPathComponent("04-file.png").path),
              "Vista holds \(images(in: "Vista"))")
    } else {
        check("3-file-to-folder", false, "Vista row not found")
    }

    // 4. Promised file (as the screenshot thumbnail) → the library itself
    activateSources()
    if let rootRow = outlineRow("Library").flatMap(frame) {
        drag(from: sourcePoint(promiseSource), to: center(rootRow))
        check("4-promise-to-library: a promised screenshot dropped on Library is saved there",
              waitFor(6) { exists("promised-shot.png") }, "library holds \(images(in: ""))")
    } else {
        check("4-promise-to-library", false, "Library row not found")
    }

    // 5. Library → list
    activateTarget(target)
    let countBefore = rows(of: "batch-table").count
    if waitFor(4, { outlineRow("promised-shot") != nil }),
       let shot = outlineRow("promised-shot").flatMap(frame), let drop = listDropPoint() {
        drag(from: center(shot), to: drop)
        check("5-library-to-list: a screenshot dragged from the library joins the list",
              waitFor(6) { rows(of: "batch-table").count == countBefore + 1 },
              "rows \(countBefore) → \(rows(of: "batch-table").count)")
    } else {
        check("5-library-to-list", false, "promised-shot row not found")
    }

    // 6. Library → folder (a move)
    activateTarget(target)
    if let shot = outlineRow("promised-shot").flatMap(frame), let kkr = outlineRow("KKR").flatMap(frame) {
        drag(from: center(shot), to: center(kkr))
        check("6-move-to-folder: a screenshot dragged from the library onto KKR moves there",
              waitFor(5) { exists("KKR/promised-shot.png") && !exists("promised-shot.png") },
              "KKR holds \(images(in: "KKR")), library holds \(images(in: ""))")
    } else {
        check("6-move-to-folder", false, "rows not found")
    }

    // 7. Promised file → list
    activateSources()
    let countBeforePromise = rows(of: "batch-table").count
    if let drop = listDropPoint() {
        drag(from: sourcePoint(promiseSource), to: drop)
        check("7-promise-to-list: a promised screenshot dropped on the list is added",
              waitFor(8) { rows(of: "batch-table").count == countBeforePromise + 1 },
              "rows \(countBeforePromise) → \(rows(of: "batch-table").count)")
    } else {
        check("7-promise-to-list", false, "list not found")
    }

    // The drag sources are done with; their window would cover the Save button.
    DispatchQueue.main.sync { window.orderOut(nil) }

    // 8. One row selected → Save takes only that row
    activateTarget(target)
    let listed = rows(of: "batch-table").count
    let pdfsAtStart = pdfs()
    var firstPDF: String?
    if let row = rows(of: "batch-table").first(where: { texts(in: $0).contains { $0.hasPrefix("01-company") } }).flatMap(frame),
       element(identifier: "save-button") != nil {
        click(grabPoint(row))
        let label = "1 of \(listed) screenshots selected"
        let announced = waitFor(4) { anyText(containing: label) != nil }
        if let button = element(identifier: "save-button").flatMap(frame) { click(center(button)) }
        let saved = waitFor(30) { pdfs().subtracting(pdfsAtStart).count == 1 }
        firstPDF = pdfs().subtracting(pdfsAtStart).first
        pause(0.5)
        let pages = firstPDF.map(pageCount) ?? 0
        check("8-save-selected: with 1 of \(listed) rows selected, Save says so and the PDF holds that row only",
              announced && saved && pages == 1 && rows(of: "batch-table").count == listed,
              "announced \(announced), new PDFs \(pdfs().subtracting(pdfsAtStart)), pages \(pages), rows \(rows(of: "batch-table").count)")
    } else {
        check("8-save-selected", false, "the 01-company row or the Save button wasn't found")
    }

    // 9. The "Saved …" bar stays until its ✕ is clicked
    if waitFor(6, { element(identifier: "saved-banner-close") != nil }) {
        let counted = anyText(containing: "1 of \(listed) screenshots ·") != nil
        pause(5) // no timeout: it is still there
        let stayed = element(identifier: "saved-banner-close") != nil
        // Three other rows are still waiting, so the bar offers to take off
        // only the saved one, not to empty the list.
        let keepsOthers = element(identifier: "saved-banner-remove-saved") != nil
            && element(identifier: "saved-banner-new-batch") == nil
        if let close = element(identifier: "saved-banner-close").flatMap(frame) { click(center(close)) }
        check("9-dismiss-banner: the Saved bar counts what was saved, stays, and goes away with its ✕",
              counted && stayed && keepsOthers && waitFor(4) { element(identifier: "saved-banner-close") == nil },
              "counted \(counted), stayed \(stayed), offers to remove only the saved row \(keepsOthers)")
    } else {
        check("9-dismiss-banner", false, "no Saved bar appeared")
    }

    // 10. Empty space clears the selection → ⌘S saves the whole list
    let pdfsBeforeAll = pdfs()
    if let empty = listDropPoint() {
        click(empty)
        let cleared = waitFor(4) { anyText(containing: "screenshots selected") == nil }
        key(1, flags: .maskCommand) // ⌘S
        let saved = waitFor(40) { pdfs().subtracting(pdfsBeforeAll).count == 1 }
        pause(0.5)
        let pages = pdfs().subtracting(pdfsBeforeAll).first.map(pageCount) ?? 0
        check("10-save-all: a click on empty space clears the selection, and ⌘S saves every row",
              cleared && saved && pages >= listed,
              "cleared \(cleared), new PDFs \(pdfs().subtracting(pdfsBeforeAll)), pages \(pages) for \(listed) rows")
    } else {
        check("10-save-all", false, "list not found")
    }

    // 11. Esc acknowledges the bar
    if waitFor(6, { element(identifier: "saved-banner-close") != nil }) {
        let newBatch = element(identifier: "saved-banner-new-batch") != nil
        key(53) // Esc
        check("11-escape-banner: with every row saved the bar offers New Batch, and Esc dismisses it",
              newBatch && waitFor(4) { element(identifier: "saved-banner-close") == nil }, "New Batch offered \(newBatch)")
    } else {
        check("11-escape-banner", false, "no Saved bar appeared")
    }

    // 12. Double-click a PDF in the sidebar: selected, actions shown, not opened
    let previewID = "com.apple.Preview"
    let previewWasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: previewID).isEmpty
    let pdfName = firstPDF.map(sidebarName) ?? ""
    if !pdfName.isEmpty, waitFor(6, { outlineRow(pdfName) != nil }), let row = outlineRow(pdfName).flatMap(frame) {
        doubleClick(center(row))
        let selected = waitFor(4) { outlineRow(pdfName).map(isSelected) ?? false }
        let panel = waitFor(4) {
            element(identifier: "panel-open") != nil && element(identifier: "panel-copyPDF") != nil
                && element(identifier: "panel-move") != nil && anyText(containing: "· 1 page ·") != nil
        }
        pause(2)
        let previewOpened = !previewWasRunning
            && !NSRunningApplication.runningApplications(withBundleIdentifier: previewID).isEmpty
        check("12-double-click-pdf: double-clicking a PDF selects it and shows its actions, without opening it",
              selected && panel && !previewOpened,
              "selected \(selected), panel \(panel), Preview opened \(previewOpened)")
    } else {
        check("12-double-click-pdf", false, "the saved PDF’s row (\(pdfName)) wasn't found in the sidebar")
    }

    // 13. Quick Look from the panel; the sidebar keeps the keyboard, so Space closes it
    let windowsBefore = windowCount()
    if let button = element(identifier: "panel-quickLook").flatMap(frame) {
        click(center(button))
        let opened = waitFor(8) { windowCount() > windowsBefore }
        pause(2)
        let stayed = windowCount() > windowsBefore
        check("13-quick-look: the panel's Quick Look button opens a Quick Look window",
              opened && stayed, "windows \(windowsBefore) → \(windowCount())")
        // The sidebar still has the keyboard: ↑ selects the PDF above, and
        // the open panel follows the selection, as in Finder.
        key(126) // ↑
        let moved = waitFor(6) { (element(identifier: "panel-title").map(describe) ?? "").contains(" 2.pdf") }
        pause(1.5)
        let says = quickLookSays()
        let followed = says.isEmpty || says.contains(" 2.pdf")
        check("13a-quick-look-arrows: with Quick Look open, ↑ moves the sidebar selection and the panel follows it",
              moved && followed && windowCount() > windowsBefore,
              "selection moved \(moved), Quick Look says “\(says.prefix(120))”\(says.isEmpty ? " (nothing readable: see the screenshot)" : "")")
        key(125) // ↓ back to the first PDF
        _ = waitFor(4) { !(element(identifier: "panel-title").map(describe) ?? "").contains(" 2.pdf") }
        key(49) // Space
        check("13b-quick-look-space: Space closes Quick Look again",
              waitFor(5) { windowCount() == windowsBefore }, "windows now \(windowCount())")
        if windowCount() > windowsBefore { key(53) }
    } else {
        check("13-quick-look", false, "no Quick Look button in the panel")
    }

    // 14. Used Screenshots: the originals of each PDF, with a record of it
    let pdfBase = firstPDF.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? ""
    let usedFolder = "Used Screenshots/\(pdfBase)"
    let kept = images(in: usedFolder)
    let recordText = (try? String(contentsOf: library.appendingPathComponent("\(usedFolder)/used.json"), encoding: .utf8)) ?? ""
    let recorded = !pdfBase.isEmpty && recordText.contains("\(pdfBase).pdf") && recordText.contains("01-company.png")
        && exists("\(usedFolder)/About these screenshots.md")
    let allKept = images(in: "Used Screenshots/\(pdfBase) 2").count
    var toScreenshots = false
    var backToPDF = false
    if let button = element(identifier: "panel-showUsed").flatMap(frame) {
        click(center(button))
        // The batch's folder (named after the PDF) is under Used Screenshots, at the bottom.
        toScreenshots = waitFor(5) { outlineRows(pdfBase).last.map(isSelected) ?? false }
            && waitFor(4) { element(identifier: "panel-showPDF") != nil }
        // Back by way of the Library menu, which lists the same actions.
        if pressMenu("Library", "Show Its PDF") {
            backToPDF = waitFor(5) { outlineRow(pdfName).map(isSelected) ?? false }
        } else {
            print("  the Library menu has no “Show Its PDF” item")
        }
    }
    // Step 1 filed 01-company in KKR; once used in a PDF, that file moved to
    // the storage. So did promised-shot, which step 6 moved to KKR after it
    // had joined the list from the library.
    let movedOut = !exists("KKR/01-company.png") && recordText.contains("KKR/01-company.png")
        && !exists("KKR/promised-shot.png")
    check("14-used-screenshots: each PDF's screenshots are kept with a record, and the PDF leads to them and back",
          kept.count == 1 && (kept.first?.hasPrefix("01 01-company") ?? false) && recorded && movedOut
              && allKept == listed && toScreenshots && backToPDF,
          "kept \(kept), record names the PDF and the screenshot \(recorded), filed copy moved out of KKR \(movedOut), "
              + "second PDF kept \(allKept) of \(listed), PDF → screenshots \(toScreenshots), screenshots → PDF \(backToPDF)")

    // 15. Delete removes a row; ⌘Z brings it back
    if let row = rows(of: "batch-table").first(where: { texts(in: $0).contains { $0.hasPrefix("01-company") } }).flatMap(frame) {
        click(grabPoint(row))
        key(51) // Delete
        let removed = waitFor(4) { rows(of: "batch-table").count == listed - 1 }
        key(6, flags: .maskCommand) // ⌘Z
        let restored = waitFor(4) { rows(of: "batch-table").count == listed }
            && batchNames().contains { $0.hasPrefix("01-company") }
        check("15-undo-remove: Delete removes the selected row and ⌘Z brings it back",
              removed && restored, "removed \(removed), restored \(restored), rows \(batchNames())")
    } else {
        check("15-undo-remove", false, "the 01-company row wasn't found")
    }

    runLaterSteps(target: target, firstPDF: firstPDF)

    print(failures == 0 ? "All drag steps passed" : "\(failures) drag step(s) failed")
    return failures == 0 ? 0 : 1
}

/// Steps 17 to 24: what was added after the review.
func runLaterSteps(target: NSRunningApplication, firstPDF: String?) {
    let pdfName = firstPDF.map(sidebarName) ?? ""
    let pdfBase = firstPDF.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? ""
    func rowFrame(_ prefix: String) -> CGRect? {
        rows(of: "batch-table").first(where: { texts(in: $0).contains { $0.hasPrefix(prefix) } }).flatMap(frame)
    }
    func undo() { key(6, flags: .maskCommand) }

    // 17. Collect: a screenshot saved to the screenshot folder joins the list
    activateTarget(target)
    let beforeCollect = rows(of: "batch-table").count
    if let toggle = control("collect-toggle", titled: "Collect").flatMap(frame) {
        click(center(toggle))
        pause(2) // what is in the folder now is not collected
        let shot = out.appendingPathComponent("shots/Screenshot 2026-12-06 at 10.15.32.png")
        try? FileManager.default.copyItem(at: fixtures.appendingPathComponent("06-collect.png"), to: shot)
        let collected = waitFor(12) { rows(of: "batch-table").count == beforeCollect + 1 }
        check("17-collect-saved: with Collect on, a screenshot saved to the screenshot folder joins the list",
              collected && FileManager.default.fileExists(atPath: shot.path),
              "rows \(beforeCollect) → \(rows(of: "batch-table").count)")
        if let off = control("collect-toggle", titled: "Collect").flatMap(frame) { click(center(off)) }
    } else {
        check("17-collect-saved", false, "no Collect button found")
    }
    let listed = rows(of: "batch-table").count

    // 18. Search: a word on a page finds the PDF, with the page and the words around it
    if let field = element(identifier: "library-search").flatMap(frame) {
        click(center(field))
        typeText("charlie")
        let found = waitFor(15) { element(identifier: "search-hit") != nil }
        let said = element(identifier: "search-hit").map(describe) ?? ""
        let snippet = said.localizedCaseInsensitiveContains("CHARLIE") && said.contains("p. ")
        if let hit = element(identifier: "search-hit").flatMap(frame) { click(CGPoint(x: hit.midX, y: hit.minY + 12)) }
        let selected = waitFor(5) {
            (element(identifier: "panel-title").map(describe) ?? "").contains(" 2.pdf")
        }
        check("18-search: a word from a page finds its PDF, shows the page and the words, and selects it",
              found && snippet && selected, "found \(found), the hit says “\(said.prefix(160))”, selected \(selected)")
        if let clear = element(identifier: "library-search-clear").flatMap(frame) { click(center(clear)) }
        _ = waitFor(4) { element(identifier: "search-hit") == nil }
    } else {
        check("18-search", false, "no search field in the sidebar")
    }

    // 19. Compact rows
    activateTarget(target)
    let tall = rows(of: "batch-table").first.flatMap(frame)?.height ?? 0
    if let toggle = control("compact-toggle", titled: "Compact").flatMap(frame) {
        click(center(toggle))
        let small = waitFor(4) { (rows(of: "batch-table").first.flatMap(frame)?.height ?? 999) < 60 }
        let height = rows(of: "batch-table").first.flatMap(frame)?.height ?? 0
        check("19-compact-rows: Compact makes the rows small", small && tall > 80, "row height \(tall) → \(height)")
        if let back = control("compact-toggle", titled: "Compact").flatMap(frame) { click(center(back)) }
        _ = waitFor(4) { (rows(of: "batch-table").first.flatMap(frame)?.height ?? 0) > 80 }
    } else {
        check("19-compact-rows", false, "no Compact button found")
    }

    // 20. Return renames a row; ⌘Z takes it back
    if let row = rowFrame("promised-two") {
        click(grabPoint(row))
        key(36) // Return
        var renamed = false
        if waitFor(5, { textField(startingWith: "promised-two") != nil }),
           let field = textField(startingWith: "promised-two").flatMap(frame) {
            click(center(field))
            key(0, flags: .maskCommand) // ⌘A: the new name replaces the old
            typeText("renamed row")
            if let confirm = button(titled: "Rename").flatMap(frame) {
                click(center(confirm))
            } else {
                key(36)
            }
            renamed = waitFor(5) { batchNames().contains("renamed row") }
            if !renamed { key(53) } // leave no sheet open
        }
        var restored = false
        if renamed, let again = rowFrame("renamed row") {
            click(grabPoint(again))
            undo()
            restored = waitFor(5) { batchNames().contains { $0.hasPrefix("promised-two") } }
        }
        check("20-rename-undo: Return renames the selected row and ⌘Z takes the rename back",
              renamed && restored, "renamed \(renamed), restored \(restored), rows \(batchNames())")
    } else {
        check("20-rename-undo", false, "the promised-two row wasn't found")
    }

    // 21. Esc clears the list's selection
    if let row = rowFrame("promised-two") {
        click(grabPoint(row))
        let chosen = waitFor(4) { anyText(containing: "screenshots selected") != nil }
        key(53) // Esc
        check("21-escape-selection: Esc in the list clears the selection, so Save takes everything again",
              chosen && waitFor(4) { anyText(containing: "screenshots selected") == nil }, "selected first \(chosen)")
    } else {
        check("21-escape-selection", false, "the promised-two row wasn't found")
    }

    // 22. Save one selected row, then take only that row off the list; ⌘Z puts it back
    let pdfsBeforePartial = pdfs()
    if let row = rowFrame("promised-two") {
        click(grabPoint(row))
        key(1, flags: .maskCommand) // ⌘S
        let saved = waitFor(30) { pdfs().subtracting(pdfsBeforePartial).count == 1 }
        var removed = false
        if waitFor(6, { element(identifier: "saved-banner-remove-saved") != nil }),
           let remove = element(identifier: "saved-banner-remove-saved").flatMap(frame) {
            click(center(remove))
            removed = waitFor(4) { rows(of: "batch-table").count == listed - 1 }
                && !batchNames().contains { $0.hasPrefix("promised-two") }
                && element(identifier: "saved-banner-close") == nil
        }
        var back = false
        if removed, let any = rows(of: "batch-table").first.flatMap(frame) {
            click(grabPoint(any))
            undo()
            back = waitFor(4) { rows(of: "batch-table").count == listed }
        }
        check("22-remove-saved: after saving 1 selected row the Saved bar takes only that row off the list; ⌘Z puts it back",
              saved && removed && back, "saved \(saved), removed only it \(removed), back \(back), rows \(batchNames())")
    } else {
        check("22-remove-saved", false, "the promised-two row wasn't found")
    }

    // 23. Clear empties the list (after asking); ⌘Z brings it back
    if let clear = control("clear-button", titled: "Clear").flatMap(frame) {
        click(center(clear))
        var emptied = false
        if waitFor(5, { button(titled: "Remove All") != nil }), let confirm = button(titled: "Remove All").flatMap(frame) {
            click(center(confirm))
            emptied = waitFor(4) { rows(of: "batch-table").isEmpty }
        }
        var back = false
        if emptied {
            undo()
            back = waitFor(5) { rows(of: "batch-table").count == listed }
        } else {
            key(53) // leave no dialog open
        }
        check("23-clear-undo: Clear empties the list and ⌘Z brings every row back",
              emptied && back, "emptied \(emptied), back \(back), rows \(batchNames())")
    } else {
        check("23-clear-undo", false, "no Clear button found")
    }

    // 24. Redo a PDF: its screenshots come back, Save replaces it, ⌘Z restores the list
    let pdfsBeforeRedo = pdfs()
    let stamp = firstPDF.map(modified) ?? .distantPast
    if !pdfName.isEmpty, let row = outlineRow(pdfName).flatMap(frame) {
        click(center(row))
        var onList = false
        if waitFor(5, { element(identifier: "panel-redo") != nil }), let redo = element(identifier: "panel-redo").flatMap(frame) {
            click(center(redo))
            // The list isn't empty, so it asks first.
            if waitFor(6, { button(titled: "Replace List") != nil }), let confirm = button(titled: "Replace List").flatMap(frame) {
                click(center(confirm))
            }
            onList = waitFor(10) { rows(of: "batch-table").count == 1 && anyText(containing: "Replaces “") != nil }
                && batchNames().contains { $0.hasPrefix("01-company") }
        }
        var replaced = false
        var noNewFile = false
        var rewritten = false
        var oneBatch = false
        var back = false
        if onList {
            pause(1.2) // a later modification time than the first save's
            key(1, flags: .maskCommand) // ⌘S replaces
            replaced = waitFor(30) { anyText(containing: "Replaced “") != nil }
            pause(0.5)
            noNewFile = pdfs() == pdfsBeforeRedo
            rewritten = (firstPDF.map(modified) ?? .distantPast) > stamp && (firstPDF.map(pageCount) ?? 0) == 1
            let folders = ((try? FileManager.default.contentsOfDirectory(
                atPath: library.appendingPathComponent("Used Screenshots").path)) ?? []).filter { $0.hasPrefix(pdfBase) }
            // Three PDFs so far (the first, " 2" and " 3"): still three folders, and the first's holds one screenshot.
            oneBatch = images(in: "Used Screenshots/\(pdfBase)").count == 1 && folders.count == pdfsBeforeRedo.count
            key(53) // dismiss the Saved bar
            if let any = rows(of: "batch-table").first.flatMap(frame) { click(grabPoint(any)) }
            undo()
            back = waitFor(5) { rows(of: "batch-table").count == listed && anyText(containing: "Replaces “") == nil }
        } else if button(titled: "Cancel") != nil {
            key(53) // leave no alert open
        }
        check("24-redo-replace: Redo PDF puts its screenshots on the list, Save replaces the PDF, ⌘Z restores the list",
              onList && replaced && noNewFile && rewritten && oneBatch && back,
              "on the list \(onList), replaced \(replaced), no new file \(noNewFile), rewritten \(rewritten), "
                  + "one folder of kept screenshots per PDF \(oneBatch), list back \(back): \(batchNames())")
    } else {
        check("24-redo-replace", false, "the first PDF’s row (\(pdfName)) wasn't found")
    }
}

/// `drag-test --rows N OUT`: the list holds N screenshots (after a relaunch).
func countRows() -> Int32 {
    guard AXIsProcessTrusted() else {
        print("SKIP: this runner gives no Accessibility permission")
        return 0
    }
    guard let target = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
        print("FAIL: the app isn't running")
        return 1
    }
    appElement = AXUIElementCreateApplication(target.processIdentifier)
    let expected = Int(arguments[2]) ?? 1
    let found = waitFor(20) { rows(of: "batch-table").count == expected }
    check("16-list-restored: after quitting and reopening, the list still holds its \(expected) screenshots",
          found, "rows \(batchNames())")
    return found ? 0 : 1
}

/// `drag-test --fits x OUT`, with the app open on an empty library: the
/// window fits the screen with the Save button in view, and the sidebar
/// says how to start. (A hint that insisted on its own height once made the
/// window taller than the screen.)
func checkFits() -> Int32 {
    guard AXIsProcessTrusted() else {
        print("SKIP: this runner gives no Accessibility permission")
        return 0
    }
    guard let target = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
        print("FAIL: the app isn't running")
        return 1
    }
    appElement = AXUIElementCreateApplication(target.processIdentifier)
    let ready = waitFor(20) { element(identifier: "save-button") != nil }
    let windows: [AXUIElement] = attribute(appElement, kAXWindowsAttribute as String) ?? []
    let windowFrame = windows.first.flatMap(frame) ?? .zero
    let saveFrame = element(identifier: "save-button").flatMap(frame) ?? .zero
    let hint = anyText(containing: "Your library is empty") != nil
    let fits = ready && windowFrame.height > 0 && windowFrame.maxY <= screenHeight + 1
        && saveFrame.height > 0 && saveFrame.maxY < screenHeight
    check("0-empty-library: with an empty library the window fits the screen, Save is in view, and the sidebar says how to start",
          fits && hint, "window \(windowFrame), screen height \(screenHeight), Save button \(saveFrame), hint shown \(hint)")
    return fits && hint ? 0 : 1
}

DispatchQueue.global(qos: .userInitiated).async {
    let code = fitsMode ? checkFits() : (rowsMode ? countRows() : runSteps())
    DispatchQueue.main.async { exit(code) }
}
// Give up rather than hang CI.
DispatchQueue.main.asyncAfter(deadline: .now() + 900) {
    print("FAIL: drag test timed out")
    exit(1)
}
app.run()
