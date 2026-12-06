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
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            // The tree stays alive under the search results (it keeps the
            // selection the action panel works on), just out of sight.
            ZStack {
                LibraryOutline(library: library)
                    .opacity(library.isSearching ? 0 : 1)
                    .allowsHitTesting(!library.isSearching)
                if library.isSearching { SearchResults() }
            }
            if library.nodes.isEmpty && !library.isSearching { EmptyLibraryHint() }
            SelectionPanel()
            footer
        }
        .onChange(of: library.searchFocusRequests) { _ in searchFocused = true }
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

    /// Finds PDFs by what they say, and anything by name (⌘F).
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search names and PDF text", text: $library.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityIdentifier("library-search")
                .onExitCommand { library.searchText = "" }
            if !library.searchText.isEmpty {
                Button {
                    library.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("library-search-clear")
                .help("Back to the folders")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .help("Find a PDF by any words in it (“vista fund”), or a PDF, screenshot or folder by name (⌘F)")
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

/// What a search found, in place of the tree: names first, then PDFs whose
/// text has the words, with the page and the words around the match. A
/// click selects the item (its actions appear in the panel below).
@MainActor
struct SearchResults: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("search-summary")
                ForEach(library.searchHits) { hit in
                    Button {
                        library.show(hit.url)
                    } label: {
                        row(hit)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search-hit")
                    .onDrag { NSItemProvider(contentsOf: hit.url) ?? NSItemProvider() }
                }
            }
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        if library.searching && library.searchHits.isEmpty { return "Searching…" }
        let count = library.searchHits.count
        if count == 0 { return "Nothing in the library has those words. Every word must appear, in the name or the PDF’s text." }
        return "\(count) found. Click one for its actions below."
    }

    private func row(_ hit: SearchHit) -> some View {
        let selected = library.selection == hit.url.path
        return HStack(alignment: .top, spacing: 7) {
            icon(hit)
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(hit.url.deletingPathExtension().lastPathComponent)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(place(hit))
                    .font(.caption2)
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                if let snippet = hit.snippet {
                    Text((hit.page.map { "p. \($0): " } ?? "") + snippet)
                        .font(.caption)
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
        .padding(.horizontal, 6)
    }

    @ViewBuilder private func icon(_ hit: SearchHit) -> some View {
        switch hit.kind {
        case .pdf:
            Image(nsImage: PDFIcon.image(side: 20, emphasized: library.selection == hit.url.path))
        case .image:
            Image(systemName: "photo")
        case .folder:
            Image(systemName: "folder")
        }
    }

    /// "Library › KKR", where the item is.
    private func place(_ hit: SearchHit) -> String {
        let folder = hit.url.deletingLastPathComponent()
        return (["Library"] + Library.relativeComponents(of: folder, root: library.root)).joined(separator: " › ")
    }
}

/// Shown under an empty library: what the sidebar is for, and the first step.
@MainActor
struct EmptyLibraryHint: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your library is empty")
                .font(.callout.weight(.semibold))
            // No fixedSize here: a text that insists on its full height makes
            // the window's minimum height whatever that text needs at the
            // narrowest width SwiftUI tries, which is taller than a screen.
            Text("Saved PDFs are filed here, in folders you make: one per sponsor, company or topic. Select a folder, then ⌘S saves into it. Screenshots can be filed too, by dragging them onto a folder.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("New Folder…") { library.newFolderParent = library.root }
                    .accessibilityIdentifier("empty-new-folder")
                Button("Choose Library Folder…") { library.chooseRoot() }
            }
            .controlSize(.small)
            Text("It lives at \(library.root.path), so Finder, Claude Code and Codex see the same files.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(3)
                .truncationMode(.middle)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
        .accessibilityIdentifier("empty-library-hint")
    }
}

/// Settings window (⌘,): where the library lives and how files are named.
@MainActor
struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var store: ShotStore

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
            Section("Collect") {
                Toggle("Also collect screenshots macOS saves as files (⌘⇧3, ⌘⇧4, ⌘⇧5)", isOn: $store.collectSavedScreenshots)
                Text("While Collect is on, new screenshots in \(ShotStore.screenshotFolder().path) are added to the list as they appear; the files stay where they are. Copied screenshots (⌃⇧⌘4) are always collected. macOS may ask once to let the app see that folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
