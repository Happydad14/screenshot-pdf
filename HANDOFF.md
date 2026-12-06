# Handoff

## 2026-12-06 (night): the recommended features, all built

Bryan, on the list of recommendations at the end of the review: "Yes add
all of that".

- **Collect takes ordinary screenshots** (`ScreenshotWatch`): while Collect
  is on, new files in macOS's screenshot folder that carry macOS's
  screenshot mark (the `kMDItemIsScreenCapture` extended attribute) or its
  name prefix are added once their size has stopped changing. Files already
  there, and other images, are not. The file is left in place. Settings →
  Collect turns it off. First use may bring macOS's "access your Desktop
  folder" prompt.
- **Search** (`LibrarySearch`): a field at the top of the sidebar (⌘F).
  All words must match, in the name or the PDF's text (`.md`, or the PDF's
  own text layer when there is no `.md`); results show page and snippet.
  The tree stays alive under the results so the action panel keeps working.
- **Redo a PDF** (`ShotStore.beginRebuild`, `UsedShots.store(replacing:)`):
  "Redo PDF…" on a PDF or its used folder puts the screenshots back (one
  undo step restores the previous list); Save reads "Replace PDF" and
  writes over the file; the old batch of kept screenshots goes to the Trash
  and the new one takes its folder name. Survives a relaunch (session).
- **Bookmarks:** `PDFComposer` writes a PDF outline, one entry per
  screenshot, with `CGPDFContextSetOutline` (no PDFKit rewrite, so the JPEG
  passthrough is untouched).
- **Compact rows** (toolbar, ⇧⌘L), **two-line sidebar rows** (date and
  pages or pixels), **an empty-library hint** with New Folder….
- drag-test steps 17 to 24 cover these plus what was untested before:
  Return-to-rename with undo, Esc-to-deselect, "Remove the N Saved" with
  undo, Clear with undo, the Library menu (13a, 14), arrow keys in Quick
  Look (13a), and step 0: the window on an empty library.

**Found while testing** (each has a comment where it bit)

- *The empty-library hint pushed the Save button off the screen.* A SwiftUI
  `Text` with `.fixedSize(vertical: true)` in the sidebar made the window's
  minimum height taller than the display. Seen only in the CI screenshot;
  step 0 (`drag-test --fits`) now checks the window fits. Don't use
  `fixedSize` on text outside a scroll view or a fixed-width form.
- *Quick Look takes the keyboard whatever it is told* (`orderFront` too), so
  the arrow keys reach the sidebar through the panel's delegate
  (`QuickLookKeys`), not by keeping the main window key.
- *Core Graphics writes no outline, and reports nothing,* unless the root
  dictionary holds only `kCGPDFOutlineChildren` and every entry has a
  `kCGPDFOutlineDestinationRect`. `context.setOutline` does not exist in
  Swift; the C name does.
- *Synthetic events inherit the last modifiers.* After a posted ⌘ shortcut,
  later clicks and letters carried ⌘ (⌘H hid the app, ⌘-clicks toggled
  selections) until the test set `flags = []` on every event it posts.

Still without a test step: Move to… (a file dialog), the Settings switches,
the over-100-pages warning.

REBUILD ON THE MAC: `cd ~/screenshot-pdf && git pull && scripts/build-app.sh --install && open "/Applications/Screenshot PDF.app"`.

## 2026-12-06 (evening): review of the whole flow, and Used Screenshots

Bryan: the four fixes "should have been already caught", so "step back and
do a full review for usability, ease of use, and of features", and "add
storage for 'used' screenshots we don't need anymore (but they should retain
info about the file they were used to create, in case there is need for
doublecheck)".

**How it was reviewed:** every flow walked end to end in the code (add →
select → save → find it → start again; file, rename, move, trash) and in the
CI screenshots of the running app, asking at each step "can this lose
something?", "is it plain what happens next?", "does the screen say what
will happen?". The earlier misses had one cause: features were checked one
at a time (does the control exist), never as a sequence a person follows.

**Found and fixed**

1. *Data loss.* A copied screenshot exists only in the list, and the list
   was memory only: quitting, closing the window (which quits) or a crash
   lost it; Delete and the row's ✕ had no undo; and after saving 3 of 8
   selected, **New Batch threw away the 5 unsaved** (a hazard the selection
   fix introduced). Now: the list is written to
   `~/Library/Application Support/Screenshot PDF/Session` as it changes and
   is back at the next launch; ⌘Z/⇧⌘Z undo add, remove, reorder, rename and
   clear; the Saved bar offers "Remove the 3 Saved from the List" instead of
   New Batch while other rows are waiting.
2. *Save takes the selection, but the selection could be invisible or
   stuck.* The highlight went grey once the keyboard was in the name field,
   and with a list longer than the window there was no empty space to click
   to clear it. Now the list's selection stays accent-coloured, the bottom
   line has "3 of 8 screenshots selected · Save All Instead", Esc in the
   list clears it, and Edit has Deselect All Screenshots (⇧⌘A). Rows that
   are already in a PDF say so (✓ in “name.pdf”).
3. *"Saves as …" was wrong when the name was taken* (it showed `X.pdf` and
   wrote `X 2.pdf`). It now shows the file that will be written.
4. *The sidebar hid the part of a name that matters.* In `KKR` every PDF is
   `KKR - … date`, and middle truncation left `KKR - Sm…026-12-06` for all
   of them. Inside a folder the redundant `KKR - ` is no longer shown
   (`Library.displayName`); the file name itself is unchanged.
5. *A saved PDF could land out of sight* (in a closed folder). After a save
   it is selected in the sidebar and its folder opens.
6. *The Saved bar crushed its own text* at ordinary window widths (title
   over four lines, a third of the list hidden). Two rows now: text, then
   buttons.
7. *Problems were shown like chatter:* a failed save was grey text for 8
   seconds. Problems are orange with a warning sign and stay longer. Over
   100 pages is flagged before saving, not only after.
8. *Actions were only discoverable by mouse.* A **Library** menu lists the
   selection's actions (the same list as the panel and right-click); the
   toolbar buttons carry their names; Return renames a list row; Quick Look
   no longer takes the keyboard, so Space closes it and the arrows browse.
9. *The sidebar forgot which folders were open* at every launch. It now
   remembers them, and a row added from a library file follows that file
   when it is moved or renamed (so it still goes to Used Screenshots).

**Used Screenshots** (`UsedShots` in the core, unit-tested)

- On every save, the screenshots that went into the PDF go to
  `<library>/Used Screenshots/<PDF name>/` as `01 name.png`… in page order,
  with `used.json` (PDF name, path, size, SHA-256, time, pages per
  screenshot, where a filed one came from) and `About these screenshots.md`
  (the same, readable).
- A screenshot filed in the library moves there; a copied or pasted one is
  written there; a file outside the library is copied, never moved.
- PDF → "Show Its Screenshots"; folder or screenshot → "Show Its PDF". The
  PDF is found by size and SHA-256, so renames and moves (in the app or in
  Finder) don't break the link; a PDF edited in place is found by its path.
- The storage is the last row of the sidebar (archive-box icon), never the
  ⌘S folder. Settings → Used screenshots turns it off.

**Choices made** (say if any is wrong): filed screenshots *move* on save
rather than being copied (they are "used"); the storage is a visible folder
in the library, not a hidden one, so Finder and Claude Code see it; each PDF
gets a full set even when two PDFs share screenshots; nothing is ever
deleted automatically.

**Tests:** drag-test steps 13b to 16 (Space closes Quick Look; used
screenshots on disk with their record, PDF ↔ screenshots; Delete then ⌘Z;
the list after a quit and relaunch) and unit tests for `UsedShots`,
`SessionStore`, `Library.displayName` and the storage's place in the scan.

**Recommended next** (all built later the same day, see the entry above)

1. *Collect plain ⌘⇧4 screenshots too.* Collect only sees copied images
   (⌃⇧⌘4). Watching the macOS screenshot folder while Collect is on would
   take the ordinary shortcut and the floating thumbnail's saves, which is
   what most people press.
2. *Search the library's text.* Every PDF has a `.md` of its text; a search
   field over those would find "which PDF had the Vista fund table".
3. *Rebuild in place.* "Add to List" from a used folder restores a batch; a
   "Replace PDF" save would overwrite the original instead of writing ` 2`.
4. *PDF bookmarks per screenshot* (names as an outline in Preview).
5. *Compact rows* for batches of 30+: the 96-pt rows show five at a time.
6. *First-run hint in an empty library* (the footer buttons are icons only).
7. *A second line in sidebar rows* (date, pages): long names still truncate
   in the middle, so two same-day PDFs with long names differ only in their
   last characters. The sidebar can be dragged wider (now up to 480 pt).

REBUILD ON THE MAC: `cd ~/screenshot-pdf && git pull && scripts/build-app.sh --install && open "/Applications/Screenshot PDF.app"`.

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
