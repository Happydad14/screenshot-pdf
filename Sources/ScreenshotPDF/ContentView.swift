import AppKit
import ShotPDFCore
import SwiftUI

@MainActor
struct ContentView: View {
    @EnvironmentObject private var store: ShotStore
    @State private var preview: Shot?
    @State private var confirmClear = false
    @State private var dropTargeted = false
    @State private var renaming: Shot.ID?
    @State private var draftName = ""

    var body: some View {
        VStack(spacing: 0) {
            if store.collecting { CollectingBanner() }
            ZStack {
                if store.shots.isEmpty {
                    EmptyState(targeted: dropTargeted)
                } else {
                    shotList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: ShotStore.dropTypes, isTargeted: $dropTargeted) { providers in
                store.add(providers: providers)
                return true
            }
            Divider()
            BottomBar()
        }
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { store.chooseFiles() } label: {
                    Label("Add Files", systemImage: "plus")
                }
                .help("Add image files or a folder of screenshots (⌘O)")
                Button { store.pasteFromClipboard() } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .help("Add the image(s) on the clipboard (⌘V)")
                Toggle(isOn: $store.collecting) {
                    Label("Collect", systemImage: store.collecting ? "record.circle.fill" : "record.circle")
                }
                .toggleStyle(.button)
                .help("While on, every image you copy is added — ⌃⇧⌘4 copies a screenshot (⇧⌘K)")
                Button { confirmClear = true } label: {
                    Label("Clear", systemImage: "trash")
                }
                .disabled(store.shots.isEmpty)
                .help("Remove all screenshots from the list")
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
        let pages = store.pageCount
        return "\(count) screenshot\(count == 1 ? "" : "s") → \(pages) page\(pages == 1 ? "" : "s")"
    }

    private var shotList: some View {
        List(selection: $store.selection) {
            ForEach(Array(store.shots.enumerated()), id: \.element.id) { index, shot in
                ShotRow(number: index + 1, shot: shot, pages: store.pageCount(for: shot)) {
                    store.remove([shot.id])
                }
                .tag(shot.id)
            }
            .onMove { store.move(from: $0, to: $1) }
            .onInsert(of: ShotStore.dropTypes) { index, providers in
                store.add(providers: providers, at: index)
            }
        }
        .onDeleteCommand { store.remove(store.selection) }
        .contextMenu(forSelectionType: Shot.ID.self) { ids in
            Button("Preview") { showPreview(ids) }
                .disabled(ids.count != 1)
            Button("Rename…") { startRename(ids) }
                .disabled(ids.count != 1)
            Button(ids.count > 1 ? "Remove \(ids.count) Screenshots" : "Remove") { store.remove(ids) }
        } primaryAction: { ids in
            showPreview(ids)
        }
    }

    private func showPreview(_ ids: Set<Shot.ID>) {
        guard ids.count == 1, let id = ids.first else { return }
        preview = store.shots.first { $0.id == id }
    }
}

@MainActor
struct ShotRow: View {
    let number: Int
    let shot: Shot
    let pages: Int
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text("\(number)")
                .font(.system(.body, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
            Image(nsImage: shot.thumbnail)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 132, height: 84)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25)))
            VStack(alignment: .leading, spacing: 3) {
                Text(shot.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove from the list")
        }
        .padding(.vertical, 4)
    }

    private var detail: String {
        var text = "\(shot.pixelWidth) × \(shot.pixelHeight) px · \(ByteCountFormatter.string(fromByteCount: Int64(shot.data.count), countStyle: .file))"
        if pages > 1 { text += " · splits into \(pages) pages" }
        return text
    }
}

@MainActor
struct EmptyState: View {
    let targeted: Bool
    @EnvironmentObject private var store: ShotStore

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
                Label("Drag in files, a folder, or the thumbnail that appears after a screenshot",
                      systemImage: "hand.draw")
                Label("Turn on Collect, then press ⌃⇧⌘4 as often as you like: each one lands here",
                      systemImage: "record.circle")
                Label("Drag rows to reorder · Delete removes · double-click previews · right-click renames",
                      systemImage: "arrow.up.arrow.down")
                Label("Pick a folder in the sidebar, name the batch, ⌘S: it’s filed there",
                      systemImage: "folder")
            }
            .foregroundStyle(.secondary)
            HStack {
                Button("Add Files…") { store.chooseFiles() }
                Button("Start Collecting") { store.collecting = true }
            }
            .controlSize(.large)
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
            Text("Collecting: every image you copy is added. ⌃⇧⌘4 copies a screenshot.")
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
                .help("Suggest a name from the heading in the first screenshot (⌥⌘L)")
                Spacer(minLength: 8)
                Button {
                    store.save()
                } label: {
                    Label("Save PDF", systemImage: "doc.richtext")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.shots.isEmpty || store.progress != nil)
                .help("Save into the selected folder (⌘S). ⇧⌘S saves somewhere else.")
            }
            HStack(spacing: 12) {
                status
                Spacer()
                Text("Saves as “\(library.fileName(for: store.batchName)).pdf”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(14)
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
            Text(notice).foregroundStyle(.secondary)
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
            store.lastSaved = nil
        } else {
            store.flash("Rename it in Finder: it was saved outside the library")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: saved.url.path))
                .resizable()
                .frame(width: 36, height: 36)
                .onDrag { NSItemProvider(contentsOf: saved.url) ?? NSItemProvider() }
                .help("Drag this PDF into Claude or Codex")
            VStack(alignment: .leading, spacing: 3) {
                Text("Saved “\(saved.url.lastPathComponent)”").fontWeight(.medium)
                Text(summary).font(.caption).foregroundStyle(.secondary)
                ForEach(warnings, id: \.self) { warning in
                    Text(warning).font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            Button("Show in Finder") { store.revealSaved() }
            Button("Open") { store.openSaved() }
            Button("Rename…") { renameSaved() }
            Button("Copy PDF") { store.copySaved() }
                .help("Put the PDF on the clipboard as a file, then paste it into a chat")
            Button("New Batch") { store.clear() }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.12)))
    }

    private var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(saved.byteCount), countStyle: .file)
        var text = "\(saved.screenshotCount) screenshots · \(saved.pageCount) pages · \(size)"
        if let textURL = saved.textURL { text += " · text in “\(textURL.lastPathComponent)”" }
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
