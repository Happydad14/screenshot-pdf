import AppKit
import ShotPDFCore
import SwiftUI
import UniformTypeIdentifiers

/// Folders, saved PDFs and filed screenshots, Finder-style. Select a folder
/// to save into it; drag screenshots and PDFs onto folders to file them, or
/// out of the window into a chat. The tree itself is `LibraryOutline`.
@MainActor
struct LibrarySidebar: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            LibraryOutline(library: library)
            SelectionPanel()
            footer
        }
            .alert("New Folder", isPresented: newFolderShown) {
                TextField("Folder name", text: $draft)
                Button("Create") {
                    if let parent = library.newFolderParent { library.createFolder(named: draft, in: parent) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Inside “\(library.newFolderParent.map { folderTitle($0) } ?? "Library")”, for a sponsor, company or topic.")
            }
            .alert("Rename", isPresented: renameShown) {
                TextField("Name", text: $draft)
                Button("Rename") {
                    if let node = library.renameTarget { library.rename(node, to: draft) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(renameMessage)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                dragLog.notice("app became active; library rescanned")
                library.refresh()
            }
            // Prompts can also be opened from menus; start each with a fresh draft.
            .onChange(of: library.newFolderParent) { parent in
                if parent != nil { draft = "" }
            }
            .onChange(of: library.renameTarget) { node in
                if let node { draft = node.name }
            }
    }

    private var renameMessage: String {
        switch library.renameTarget?.kind {
        case .folder?: return "Renames the folder in Finder too."
        case .pdf?: return "Renames the PDF and its text file in Finder too."
        default: return "Renames the file in Finder too."
        }
    }

    private var newFolderShown: Binding<Bool> {
        Binding(get: { library.newFolderParent != nil },
                set: { if !$0 { library.newFolderParent = nil } })
    }

    private var renameShown: Binding<Bool> {
        Binding(get: { library.renameTarget != nil },
                set: { if !$0 { library.renameTarget = nil } })
    }

    private func folderTitle(_ url: URL) -> String {
        url.standardizedFileURL.path == library.root.standardizedFileURL.path ? "Library" : url.lastPathComponent
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                library.newFolderParent = library.saveFolder
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .help("New folder inside the selected folder (⇧⌘N)")
            Button {
                library.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Reload the library (it also reloads when you come back to the app)")
            Spacer()
            Button {
                library.reveal(library.root)
            } label: {
                Image(systemName: "arrow.up.forward.app")
            }
            .help("Show the library folder in Finder: \(library.root.path)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Settings window (⌘,): where the library lives and how files are named.
@MainActor
struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        Form {
            Section("Library") {
                LabeledContent("Folder") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(library.root.path)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        HStack {
                            Button("Choose…") { library.chooseRoot() }
                            Button("Show in Finder") { library.reveal(library.root) }
                        }
                    }
                }
            }
            Section("Used screenshots") {
                Toggle("Keep each PDF’s screenshots in “Used Screenshots”", isOn: $library.keepUsed)
                Text("When a PDF is saved, the screenshots that went into it are stored in the library’s Used Screenshots folder, one folder per PDF, in page order, with a record of the PDF they made. Screenshots filed in the library move there; copied or pasted ones are written there; files elsewhere on the Mac are left where they are.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("File names") {
                Toggle("Start with the folder’s name", isOn: $library.prefixFolderName)
                Toggle("End with the date", isOn: $library.addDate)
                LabeledContent("Example") {
                    Text(Library.fileName(name: "Portfolio",
                                          folderName: library.prefixFolderName ? "KKR" : nil,
                                          date: library.addDate ? Date() : nil) + ".pdf")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(.vertical, 8)
    }
}
