import AppKit
import SwiftUI

@main
struct ScreenshotPDFApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ShotStore.shared
    @StateObject private var library = LibraryStore.shared

    var body: some Scene {
        Window("Screenshot PDF", id: "main") {
            NavigationSplitView {
                LibrarySidebar()
                    .navigationSplitViewColumnWidth(min: 200, ideal: 280, max: 480)
            } detail: {
                ContentView()
                    .frame(minWidth: 740, minHeight: 540)
            }
            .environmentObject(store)
            .environmentObject(library)
        }
        .defaultSize(width: 1180, height: 760)
        .commands { AppCommands(store: store, library: library) }

        Settings {
            SettingsView()
                .environmentObject(library)
                .environmentObject(store)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DropReader.clearTemporaryFiles()
        ShotStore.shared.installPasteKey()
        ShotStore.shared.restoreSession()
    }

    /// The list is written as it changes; this catches the last half second.
    func applicationWillTerminate(_ notification: Notification) {
        ShotStore.shared.saveSession(wait: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Images dropped on the Dock icon, opened with "Open With → Screenshot
    /// PDF", or passed to `open -a "Screenshot PDF" a.png b.png`.
    func application(_ application: NSApplication, open urls: [URL]) {
        ShotStore.shared.add(urls.map { ShotInput.file($0) })
    }
}

@MainActor
struct AppCommands: Commands {
    @ObservedObject var store: ShotStore
    @ObservedObject var library: LibraryStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Screenshots…") { store.chooseFiles() }
                .keyboardShortcut("o")
            Button("New Folder…") { library.newFolderParent = library.saveFolder }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        // ⌘Z for the list (remove, reorder, rename, clear); typing in a text
        // field still undoes as usual.
        CommandGroup(replacing: .undoRedo) {
            Button(store.undoTitle) { store.undo() }
                .keyboardShortcut("z")
            Button(store.redoTitle) { store.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        // The sidebar selection's actions: the same list as its panel and
        // its right-click menu.
        CommandGroup(after: .toolbar) {
            Toggle("Compact List", isOn: $store.compactRows)
                .keyboardShortcut("l", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Library…") { library.searchFocusRequests += 1 }
                .keyboardShortcut("f")
        }
        CommandMenu("Library") {
            ForEach(library.actions(for: library.selectedNodes)) { action in
                if action.separatorBefore { Divider() }
                Button(action.title) { action.run() }
            }
        }
        CommandGroup(replacing: .saveItem) {
            Button(store.saveScope.isPartial ? "Save \(store.saveScope.indices.count) Selected as PDF" : "Save PDF") { store.save() }
                .keyboardShortcut("s")
                .disabled(store.shots.isEmpty || store.progress != nil)
            Button(store.saveScope.isPartial ? "Save \(store.saveScope.indices.count) Selected As…" : "Save PDF As…") { store.saveAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(store.shots.isEmpty || store.progress != nil)
            Divider()
            Button("Suggest Name") { store.suggestName() }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(store.shots.isEmpty || store.suggesting)
            Button("Show Library in Finder") { library.reveal(library.root) }
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Paste Screenshots") { store.pasteFromClipboard() }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            Toggle("Collect Copied Screenshots", isOn: $store.collecting)
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Deselect All Screenshots") { store.clearSelection() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(store.selection.isEmpty)
            Button("Remove All Screenshots") { store.clear() }
                .disabled(store.shots.isEmpty)
        }
    }
}
