# Handoff

## 2026-12-06 (later): four fixes from Bryan

Bryan (on the 2026-12-02 build): the "Saved …" message can't be dismissed;
Save includes every image even when some are selected; it's unclear how to
select a PDF on the left and act on it; PDF icons should be red.

- **Saved bar:** has a ✕ at its right end, and Esc dismisses it while the
  main window is key. It no longer disappears by itself when the list
  changes: it stays until ✕, Esc, Rename…, New Batch or the next save.
- **Save takes the selection:** with some rows selected, ⌘S and ⇧⌘S save only
  those, in list order (`BatchSelection.scope`, unit-tested; none or all
  selected = the whole list). The button reads "Save 3 Selected", the bottom
  line and window subtitle say "3 of 8 screenshots selected", and the Saved
  bar says "3 of 8 screenshots". The list is left alone. The wand (⌥⌘L)
  reads the first selected row when rows are selected.
- **Sidebar selection:** the selected row keeps its accent colour when the
  sidebar isn't focused (`LibraryRowView`). A panel under the tree
  (`SelectionPanel`) shows the selection's name, pages, size and text file,
  with its actions as buttons. The panel and the right-click menu are both
  built from `LibraryStore.actions(for:)`. New: Quick Look (Space), Move to…
  (folder picker, library folders only), Return / ⌘↓ to open.
  **Double-click on a PDF or screenshot now selects it; it no longer opens
  Preview.** Folders still open and close on double-click.
- **Red PDF icon** (`PDFIcon`, drawn in code: red page, white "PDF") in the
  sidebar, the panel and the Saved bar (which used the Finder icon).
- The sidebar is a plain VStack (tree, panel, footer) rather than a
  safe-area inset, so the panel never covers the last rows.
- `scripts/drag-test.swift` has six more steps (8 to 13): save 1 selected row
  and count the PDF's pages, ✕ on the Saved bar, empty-space click then ⌘S
  saves all, Esc on the bar, double-click a PDF (selected, panel shown,
  Preview not launched), Quick Look opens a window.

Choices where the brief left room: the Saved bar also survives list edits
(the brief said "stays until acknowledged"); the panel shows for folders
too; the panel has the red icon, not a first-page thumbnail; Quick Look
closes with Esc or its own close button.

REBUILD ON THE MAC: `cd ~/screenshot-pdf && git pull && scripts/build-app.sh --install && open "/Applications/Screenshot PDF.app"`.

## 2026-12-06: drag and drop that works; screenshots in the library

Bryan: "when I try to drag a screenshot into a folder it just bounces back".
Cause: the sidebar (and the list) were SwiftUI `List`s, whose rows don't
reliably accept drops on macOS, and the list's rows only dragged for
reordering. The drags shipped in the 2026-12-02 build had never been
exercised (CI only launched the app). Also, the floating thumbnail after a
screenshot hands over a *promised* file, which nothing accepted.

- The sidebar is now an NSOutlineView (`LibraryOutline`) and the list an
  NSTableView (`ShotTable`). Both accept files, promised files and image
  bytes (`DropReader`); both drag out as file URLs.
- The library holds screenshots as well as PDFs. List rows dragged onto a
  folder are saved there as image files (named after the row), and that
  folder becomes the ⌘S folder. Finder files, the floating thumbnail and
  browser images can be dropped on folders too; ⌥ copies instead of moving.
  Library screenshots go back into the list by drag or right-click.
- Library code only treats a `.md` as a text file of a **PDF** (a screenshot
  never takes one along).
- `scripts/drag-test.swift` (run by `smoke-test.sh` in CI) drags with
  synthetic mouse events and checks the files and the list: seven steps.
- A second bounce the test caught: a drag from another app (Finder, the
  thumbnail) brings the app to the front while it is over a folder; the
  rescan on activation reloaded the sidebar, AppKit lost the row it was
  about to drop on, and refused the drop. The rescan now reloads only when
  the folder changed, and the outline holds any reload while a drag is over
  it. The unified log (subsystem `io.github.happydad14.screenshot-pdf`,
  category `drag`) records each drop decision: kinds and counts, no names.
- The empty state lost its two buttons (it sits under the transparent table,
  which takes the drops); the toolbar has both.

REBUILD ON THE MAC: `cd ~/screenshot-pdf && git pull && scripts/build-app.sh --install`.

## 2026-12-02 (later): library sidebar and naming

Bryan asked for "a file organizer and namer with folders". Added:

- **Library sidebar** over a real folder (default `~/Documents/Screenshot PDFs`,
  Settings ⌘, to change): nested folders, New Folder (⇧⌘N), rename, drag to
  move (PDFs from outside are copied in), Move to Trash, Open / Copy PDF /
  Show in Finder, drag a PDF out into a chat. Reloads when the app becomes
  active, so Finder changes show up.
- **Saving:** ⌘S saves straight into the selected folder as
  `<folder> - <name> <yyyy-MM-dd>.pdf` (each part optional; Settings), never
  overwriting (" 2"); ⇧⌘S keeps the Save dialog.
- **Naming:** the name field auto-fills from the first screenshot's largest
  real-word OCR line (`NameSuggester`), never over a typed name; the wand or
  ⌥⌘L re-suggests. Screenshots can be renamed (right-click), which labels
  their pages in the text layer's `.md`.
- The `.md` text file moves, renames and trashes with its PDF.

REBUILD ON THE MAC: `cd ~/screenshot-pdf && git pull && scripts/build-app.sh --install`.

Not done: no PDF bookmarks/outline per screenshot (would need a PDFKit
rewrite pass; not worth the risk to the JPEG passthrough yet), no tags or
search across the library.

## 2026-12-02: first version

Built from scratch in a Claude Code cloud session (Linux, so the first compile
was the "CI" workflow on a macOS runner).

**What it does:** paste (⌘V), drag, Add Files…, Dock-icon drop or **Collect**
(auto-adds every copied image; ⌃⇧⌘4 copies a screenshot) → reorder → **Save
PDF…**. Each page carries an invisible OCR text layer (Apple Vision, on device),
and an optional `Name.md` holds the same text page by page. Very tall captures
are split into page-shaped slices. Quality: Standard (JPEG 85 %), Compact (JPEG
70 %, ≤2400 px), Lossless.

**Bryan's steps:** clone and `scripts/build-app.sh --install` (README → Install).
Installed at `~/screenshot-pdf` and confirmed opening fine (2026-12-02).

**Decisions worth knowing**
- Native Swift rather than another Tauri/Vite app: no sync or sign-in is needed,
  and Apple's Vision OCR is the main quality lever for Claude/Codex.
- ⌘V is a local key monitor that only takes over when the clipboard holds
  images, so text fields and the Save dialog still paste text normally.
- Collect polls `NSPasteboard.changeCount` every 0.4 s under a
  `beginActivity` assertion (App Nap would otherwise throttle the timer).
  macOS's clipboard privacy prompt, where enforced, may ask once.
- Split rule: only images taller than 2.5× their width (iPhone screenshots are
  about 2.17× and stay whole); slices are 1.4× the width with 4 % overlap, and
  a remainder under 30 % folds into the previous slice.

**Not done / ideas**
- No per-page captions or a cover page; the PDF title is the file name.
- Merging an existing PDF into a batch is not supported (images only).
