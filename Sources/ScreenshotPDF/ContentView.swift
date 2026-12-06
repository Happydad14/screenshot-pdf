import AppKit
import ShotPDFCore
import SwiftUI

@MainActor
struct ContentView: View {
    @EnvironmentObject private var store: ShotStore
    @State private var preview: Shot?
    @State private var confirmClear = false
    @State private var renaming: Shot.ID?
    @State private var draftName = ""

    var body: some View {
        VStack(spacing: 0) {
            if store.collecting { CollectingBanner() }
            // The table is always there (transparent when empty) so it takes
            // every drop; the empty state shows through underneath.
            ZStack {
                if store.shots.isEmpty {
                    EmptyState(targeted: store.dropTargeted)
                }
                ShotTable(store: store,
                          onPreview: { id in preview = store.shots.first { $0.id == id } },
                          onRename: { id in startRename([id]) })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            BottomBar()
        }
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { store.chooseFiles() } label: {
                    Label("Add Files", systemImage: "plus")
                }
                .labelStyle(.titleAndIcon)
                .help("Add image files or a folder of screenshots (⌘O)")
                Button { store.pasteFromClipboard() } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .labelStyle(.titleAndIcon)
                .help("Add the image(s) on the clipboard (⌘V)")
                Toggle(isOn: $store.collecting) {
                    Label("Collect", systemImage: store.collecting ? "record.circle.fill" : "record.circle")
                }
                .toggleStyle(.button)
                .labelStyle(.titleAndIcon)
                .accessibilityIdentifier("collect-toggle")
                .help("While on, every screenshot you take (⌘⇧3, ⌘⇧4, ⌘⇧5) and every image you copy (⌃⇧⌘4) is added (⇧⌘K)")
                Toggle(isOn: $store.compactRows) {
                    Label("Compact", systemImage: "list.dash")
                }
                .toggleStyle(.button)
                .labelStyle(.titleAndIcon)
                .accessibilityIdentifier("compact-toggle")
                .help("Small rows, to see more of a long list at once (⇧⌘L)")
                Button { confirmClear = true } label: {
                    Label("Clear", systemImage: "trash")
                }
                .disabled(store.shots.isEmpty)
                .labelStyle(.titleAndIcon)
                .accessibilityIdentifier("clear-button")
                .help("Remove all screenshots from the list (⌘Z brings them back)")
            }
        }
        .confirmationDialog("Remove all \(store.shots.count) screenshots from the list?",
                            isPresented: $confirmClear) {
            Button("Remove All", role: .destructive) { store.clear() }
        }
        .sheet(item: $preview) { shot in PreviewSheet(shot: shot) }
        .alert("Rename Screenshot", isPresented: renameShown) {
            TextField("Name", text: $draftName)
            Button("Rename") { if let id = renaming { store.rename(id, to: draftName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The name labels its page in the PDF’s text and in the .md file, e.g. “KKR portfolio list”.")
        }
    }

    private var renameShown: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private func startRename(_ ids: Set<Shot.ID>) {
        guard ids.count == 1, let id = ids.first, let shot = store.shots.first(where: { $0.id == id }) else { return }
        draftName = shot.name
        renaming = id
    }

    private var subtitle: String {
        let count = store.shots.count
        guard count > 0 else { return "Paste, drop or collect screenshots" }
        let scope = store.saveScope
        if scope.isPartial {
            let pages = store.shotsToSave.reduce(0) { $0 + store.pageCount(for: $1) }
            return "\(scope.indices.count) of \(count) screenshots selected → \(pages) page\(pages == 1 ? "" : "s")"
        }
        let pages = store.pageCount
        return "\(count) screenshot\(count == 1 ? "" : "s") → \(pages) page\(pages == 1 ? "" : "s")"
    }
}

/// What the empty list shows. It sits under the (transparent) table, which
/// takes the drops, so it has no buttons of its own: the toolbar has them.
@MainActor
struct EmptyState: View {
    let targeted: Bool

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.stack")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(targeted ? Color.accentColor : .secondary)
            Text("Paste, drop or collect screenshots")
                .font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 10) {
                Label("⌘V adds what you copied: a screenshot, an image, or files copied in Finder",
                      systemImage: "doc.on.clipboard")
                Label("Drag in files, a folder, the thumbnail that appears after a screenshot, or screenshots from the library",
                      systemImage: "hand.draw")
                Label("Turn on Collect (toolbar), then take screenshots as usual (⌘⇧4): each one lands here",
                      systemImage: "record.circle")
                Label("Drag rows to reorder, onto a folder on the left to file them, or out into a chat",
                      systemImage: "arrow.up.arrow.down")
                Label("Pick a folder in the sidebar, name the batch, ⌘S: the PDF is filed there",
                      systemImage: "folder")
            }
            .foregroundStyle(.secondary)
            Text("Delete removes · Space or double-click previews · right-click renames")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.25),
                              style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                .padding(16)
        )
    }
}

@MainActor
struct CollectingBanner: View {
    @EnvironmentObject private var store: ShotStore

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "record.circle.fill").foregroundStyle(.red)
            Text(store.collectSavedScreenshots
                 ? "Collecting: take screenshots as usual (⌘⇧4, ⌘⇧3) or copy images (⌃⇧⌘4): each one lands here."
                 : "Collecting: every image you copy is added. ⌃⇧⌘4 copies a screenshot.")
            Spacer()
            Button("Stop") { store.collecting = false }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.10))
    }
}

@MainActor
struct BottomBar: View {
    @EnvironmentObject private var store: ShotStore
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let saved = store.lastSaved { SavedBanner(saved: saved) }
            HStack(spacing: 18) {
                Toggle("Searchable text (OCR)", isOn: $store.recognizeText)
                    .help("Reads the text in each screenshot on this Mac and adds it to the PDF invisibly, so Claude and Codex get exact text, not just pictures.")
                Toggle("Also save text as .md", isOn: $store.saveTextFile)
                    .disabled(!store.recognizeText)
                    .help("Writes the recognised text next to the PDF, one section per page. Handy for Codex, which reads text files more reliably than PDFs.")
                Toggle("Split tall captures", isOn: $store.splitTall)
                    .help("Cuts very tall screenshots (scrolling captures) into page-sized slices so their text stays legible.")
                Picker("Image quality", selection: $store.quality) {
                    ForEach(ImageQuality.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
                .help("Standard: sharp, small. Compact: smallest file. Lossless: original pixels, largest file.")
            }
            .toggleStyle(.checkbox)
            HStack(spacing: 10) {
                Label(library.saveFolderPath, systemImage: "folder")
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 260, alignment: .leading)
                    .help("Saves into the folder selected in the sidebar")
                TextField("Name, e.g. Portfolio", text: $store.batchName)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 160, maxWidth: 300)
                    .onSubmit { store.save() }
                    // A PDF being redone keeps its own name and folder.
                    .disabled(store.activeRebuild != nil)
                Button {
                    store.suggestName()
                } label: {
                    if store.suggesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(store.shots.isEmpty || store.suggesting)
                .help("Suggest a name from the heading in the first screenshot, or the first selected one (⌥⌘L)")
                Spacer(minLength: 8)
                Button {
                    store.save()
                } label: {
                    Label(store.saveButtonTitle, systemImage: "doc.richtext")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.shots.isEmpty || store.progress != nil)
                .accessibilityIdentifier("save-button")
                .help(store.saveScope.isPartial
                      ? "Saves only the selected screenshots, in list order (⌘S). Click empty space in the list to save them all."
                      : "Save into the selected folder (⌘S). ⇧⌘S saves somewhere else.")
            }
            if let warning = pageWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 12) {
                status
                Spacer()
                if store.saveScope.isPartial {
                    Text("\(store.saveCountLabel) selected")
                        .font(.caption.weight(.semibold))
                    Button("Save All Instead") { store.clearSelection() }
                        .buttonStyle(.link)
                        .font(.caption)
                        .accessibilityIdentifier("clear-selection")
                        .help("Clear the selection, so Save takes every screenshot (Esc in the list does the same)")
                }
                if store.activeRebuild != nil {
                    Button("Save as New Instead") { store.cancelRebuild() }
                        .buttonStyle(.link)
                        .font(.caption)
                        .accessibilityIdentifier("cancel-rebuild")
                        .help("Keep the PDF as it is and save this list as a new file")
                }
                Text(savesAsLine)
                    .font(.caption)
                    .foregroundStyle(store.activeRebuild == nil ? Color.secondary : Color.orange)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("saves-as")
            }
        }
        .padding(14)
    }

    /// The exact file ⌘S writes: the name is made unique first, so a second
    /// save of the same name reads "… 2.pdf" here before it is saved. While
    /// a PDF is being redone, it is that PDF.
    private var savesAsLine: String {
        if let redo = store.activeRebuild {
            return "Replaces “\(redo.pdf.lastPathComponent)”"
        }
        return "Saves as “\(library.plannedURL(for: store.batchName).lastPathComponent)”"
    }

    /// Known before saving: Claude reads page images only up to 100 pages.
    private var pageWarning: String? {
        let pages = store.shotsToSave.reduce(0) { $0 + store.pageCount(for: $1) }
        guard pages > 100 else { return nil }
        return "\(pages) pages: Claude looks at page images only in PDFs of up to 100 pages. Select fewer rows and save in parts."
    }

    @ViewBuilder private var status: some View {
        if let progress = store.progress {
            HStack(spacing: 10) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .frame(width: 180)
                Text("\(progress.label) \(progress.done)/\(progress.total)…")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        } else if let notice = store.notice {
            if store.noticeIsWarning {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else {
                Text(notice).foregroundStyle(.secondary).lineLimit(2)
            }
        } else {
            Text(versionLine).font(.caption).foregroundStyle(.tertiary)
        }
    }

    private var versionLine: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "dev"
        let commit = info["ScreenshotPDFCommit"] as? String
        let built = info["ScreenshotPDFBuiltAt"] as? String
        return ["Screenshot PDF \(version)", commit, built.map { "built \($0)" }]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

@MainActor
struct SavedBanner: View {
    let saved: SavedPDF
    @EnvironmentObject private var store: ShotStore
    @EnvironmentObject private var library: LibraryStore

    private func renameSaved() {
        library.refresh()
        if let node = library.node(saved.url.path) {
            library.renameTarget = node
            store.dismissSaved()
        } else {
            store.flash("Rename it in Finder: it was saved outside the library")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: PDFIcon.image(side: 36))
                    .onDrag { NSItemProvider(contentsOf: saved.url) ?? NSItemProvider() }
                    .help("Drag this PDF into Claude or Codex")
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(saved.replaced ? "Replaced" : "Saved") “\(saved.url.lastPathComponent)”")
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    ForEach(warnings, id: \.self) { warning in
                        Text(warning).font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    store.dismissSaved()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("saved-banner-close")
                .help("Dismiss this message (Esc). The PDF stays where it was saved.")
            }
            HStack(spacing: 8) {
                Button("Show in Finder") { store.revealSaved() }
                Button("Open") { store.openSaved() }
                Button("Rename…") { renameSaved() }
                Button("Copy PDF") { store.copySaved() }
                    .help("Put the PDF on the clipboard as a file, then paste it into a chat")
                Spacer(minLength: 8)
                if store.savedCoversList(saved) {
                    Button("New Batch") { store.clear() }
                        .accessibilityIdentifier("saved-banner-new-batch")
                        .help(saved.usedFolder == nil
                              ? "Empty the list and start over (⌘Z brings it back). The saved PDF stays in its folder."
                              : "Empty the list and start over (⌘Z brings it back). The PDF stays in its folder and its screenshots are kept in Used Screenshots.")
                } else {
                    // Other screenshots are still waiting: take off only the saved ones.
                    Button("Remove the \(saved.screenshotCount) Saved from the List") {
                        store.remove(saved.shotIDs)
                        store.dismissSaved()
                    }
                    .accessibilityIdentifier("saved-banner-remove-saved")
                    .help("Take the screenshots in this PDF off the list; the others stay (⌘Z brings them back)")
                }
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.12)))
    }

    private var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(saved.byteCount), countStyle: .file)
        var text = BatchSelection.countLabel(saving: saved.screenshotCount, of: saved.listCount)
        text += " · \(saved.pageCount) page\(saved.pageCount == 1 ? "" : "s") · \(size)"
        if saved.textURL != nil { text += " · text in a .md file beside it" }
        if saved.usedFolder != nil { text += " · screenshots kept in Used Screenshots" }
        text += " · drag the icon into a chat"
        return text
    }

    private var warnings: [String] {
        var list: [String] = []
        if saved.pageCount > 100 {
            list.append("Over 100 pages: Claude looks at page images only in PDFs of up to 100 pages. Split the batch.")
        }
        if saved.byteCount > 30 * 1_000_000 {
            list.append("Over 30 MB: too big for a claude.ai Project file. Try Compact quality.")
        }
        return list
    }
}

@MainActor
struct PreviewSheet: View {
    let shot: Shot
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            if let image = ImageLoading.decode(shot.data) {
                ScrollView([.vertical, .horizontal]) {
                    Image(nsImage: NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2)))
                }
            } else {
                Text("This image could not be shown.").foregroundStyle(.secondary)
            }
            HStack {
                Text(shot.name).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 720, idealWidth: 1100, minHeight: 520, idealHeight: 780)
    }
}
