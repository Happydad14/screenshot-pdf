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
window.orderFrontRegardless()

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

func outlineRow(_ title: String) -> AXUIElement? {
    rows(of: "library-outline").first { texts(in: $0).contains(title) }
}

/// The names in the list, top to bottom (each row also shows its number and
/// its size in pixels).
func batchNames() -> [String] {
    rows(of: "batch-table").compactMap { row in
        texts(in: row).first { Int($0) == nil && !$0.contains(" px") }
    }
}

// MARK: Mouse

func post(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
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

    print(failures == 0 ? "All drag steps passed" : "\(failures) drag step(s) failed")
    return failures == 0 ? 0 : 1
}

DispatchQueue.global(qos: .userInitiated).async {
    let code = runSteps()
    DispatchQueue.main.async { exit(code) }
}
// Give up rather than hang CI.
DispatchQueue.main.asyncAfter(deadline: .now() + 240) {
    print("FAIL: drag test timed out")
    exit(1)
}
app.run()
