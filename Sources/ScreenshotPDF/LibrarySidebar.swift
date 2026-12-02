import AppKit
import ShotPDFCore
import SwiftUI
import UniformTypeIdentifiers

/// Folders and saved PDFs, Finder-style. Select a folder to save into it;
/// drag PDFs onto folders to file them, or out of the window into a chat.
@MainActor
struct LibrarySidebar: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var draft = ""

    var body: some View {
        List(selection: $library.selection) {
            Section("Library") {
                RootRow()
                    .tag(library.rootID)
                OutlineGroup(library.nodes, children: \.children) { node in
                    NodeRow(node: node)
                        .tag(node.id)
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, ids.count == 1 {
                menu(for: id)
            }
        } primaryAction: { ids in
            guard let id = ids.first, let node = library.node(id), !node.isFolder else { return }
            library.open(node.url)
        }
        .safeAreaInset(edge: .bottom) { footer }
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
            Text(library.renameTarget?.isFolder == true
                 ? "Renames the folder in Finder too."
                 : "Renames the PDF and its text file in Finder too.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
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

    private func startNewFolder(in parent: URL) {
        library.newFolderParent = parent
    }

    private func startRename(_ node: LibraryNode) {
        library.renameTarget = node
    }

    @ViewBuilder
    private func menu(for id: String) -> some View {
        if id == library.rootID {
            Button("New Folder…") { startNewFolder(in: library.root) }
            Button("Show in Finder") { library.reveal(library.root) }
            Divider()
            Button("Choose Library Folder…") { library.chooseRoot() }
        } else if let node = library.node(id) {
            if node.isFolder {
                Button("New Folder Inside…") { startNewFolder(in: node.url) }
                Button("Rename…") { startRename(node) }
                Button("Show in Finder") { library.reveal(node.url) }
                Divider()
                Button("Move to Trash") { library.trash(node) }
            } else {
                Button("Open") { library.open(node.url) }
                Button("Copy PDF") { library.copy(node.url) }
                if node.hasText {
                    Button("Open Text File") { library.open(Library.sidecar(of: node.url)) }
                }
                Button("Show in Finder") { library.reveal(node.url) }
                Divider()
                Button("Rename…") { startRename(node) }
                Button("Move to Trash") { library.trash(node) }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                startNewFolder(in: library.saveFolder)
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

@MainActor
private struct RootRow: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var targeted = false

    var body: some View {
        Label("Library", systemImage: "books.vertical")
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(targeted ? Color.accentColor.opacity(0.25) : .clear))
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                library.accept(providers: providers, into: library.root)
                return true
            }
            .help(library.root.path)
    }
}

@MainActor
private struct NodeRow: View {
    let node: LibraryNode
    @EnvironmentObject private var library: LibraryStore
    @State private var targeted = false

    var body: some View {
        if node.isFolder {
            Label(node.name, systemImage: "folder")
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(targeted ? Color.accentColor.opacity(0.25) : .clear))
                .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                    library.accept(providers: providers, into: node.url)
                    return true
                }
                .onDrag { NSItemProvider(contentsOf: node.url) ?? NSItemProvider() }
        } else {
            HStack(spacing: 6) {
                Label(node.name, systemImage: "doc.richtext")
                    .lineLimit(1)
                    .truncationMode(.middle)
                if node.hasText {
                    Image(systemName: "text.alignleft")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help("Has a text file (.md) for Codex")
                }
            }
            .onDrag { NSItemProvider(contentsOf: node.url) ?? NSItemProvider() }
            .help("\(node.url.lastPathComponent): drag into Claude or Codex, or onto a folder")
        }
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
