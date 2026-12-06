# Handoff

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
