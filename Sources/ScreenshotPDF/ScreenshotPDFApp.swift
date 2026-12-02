import AppKit
import SwiftUI

@main
struct ScreenshotPDFApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ShotStore.shared

    var body: some Scene {
        Window("Screenshot PDF", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 940, height: 700)
        .commands { AppCommands(store: store) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        ShotStore.shared.installPasteKey()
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

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Screenshots…") { store.chooseFiles() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save PDF…") { store.save() }
                .keyboardShortcut("s")
                .disabled(store.shots.isEmpty || store.progress != nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Paste Screenshots") { store.pasteFromClipboard() }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            Toggle("Collect Copied Screenshots", isOn: $store.collecting)
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Remove All Screenshots") { store.clear() }
                .disabled(store.shots.isEmpty)
        }
    }
}
