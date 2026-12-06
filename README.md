# Screenshot PDF

A small Mac app that turns any number of screenshots into **one PDF**, in the
order you choose, ready to hand to Claude Code or Codex. It gets around the
per-message image cap (claude.ai takes 20 images per message) by sending one
file instead of many images.

- **Add screenshots any way you like:** ⌘V (one image, or many files copied in
  Finder), drag and drop (files, a folder, or the floating thumbnail right
  after a screenshot), **Add Files…**, drop images on the Dock icon, or
  **Collect**: switch it on, then take screenshots the usual way (**⌘⇧4**,
  **⌘⇧3**, **⌘⇧5**) or copy them (**⌃⇧⌘4**) as often as you like. Every one
  lands in the list without you switching windows.
- **Reorder** by dragging rows. **Delete** removes the selected rows,
  double-click or Space previews one, and exact duplicates are skipped.
  **Compact** (toolbar, ⇧⌘L) makes the rows small for long lists.
- **Save only some of them:** select rows (⌘-click or ⇧-click for several)
  and the button reads **Save 3 Selected**: the PDF holds just those, in list
  order. With nothing selected it saves them all: click **Save All Instead**
  beside the count, press **Esc** in the list, or click the empty space
  under it. The list stays as it is either way, and each row that is in a
  PDF says so (✓ in “name.pdf”).
- **Nothing gets lost:** **⌘Z** takes back a removed, reordered, renamed or
  cleared list (a copied screenshot exists nowhere else). The list is still
  there after you quit and reopen the app.
- **Used screenshots are kept:** when a PDF is saved, the screenshots that
  went into it are stored in **Used Screenshots** at the bottom of the
  library, one folder per PDF, numbered in page order, with a record of the
  PDF they made. See *Used Screenshots* below.
- **Name it and file it:** pick a folder in the **Library** sidebar, type a
  name (or let the app suggest one), press **⌘S**. The PDF lands in that
  folder, e.g. `KKR/KKR - Portfolio 2026-12-02.pdf`. Then **drag it** from the
  sidebar (or the green bar) into a Claude or Codex window, or **Copy PDF**
  and paste. **⇧⌘S** saves anywhere else through the usual dialog. The green
  "Saved" bar stays until you close it with its **✕** or **Esc**.
- **File the screenshots themselves:** drag rows from the list onto a folder
  in the sidebar and the images are saved there (the list keeps them, and
  that folder becomes where ⌘S saves the PDF). Screenshots dragged in from
  Finder or straight from the floating thumbnail land in a folder the same
  way.

## Library: folders and names

The sidebar is a real folder on disk, by default
`~/Documents/Screenshot PDFs` (change it in **Settings, ⌘,**), so Finder,
Claude Code and Codex see exactly what the app shows.

- **Folders:** make as many as you like, nested (e.g. `Sponsors/KKR`,
  `Companies/Acme`, `Conferences/GGC 2026`). Use **⇧⌘N**, the folder button
  under the sidebar, or right-click → New Folder Inside.
- **Filing:** the library holds PDFs and screenshots. Drag either (or whole
  folders) onto a folder to move them; hold ⌥ to copy. Screenshots dragged
  from the list, from Finder or from the floating thumbnail after ⌘⇧4, and
  PDFs from Finder (e.g. Downloads), are copied in.
- **Select, then act:** click (or double-click) a PDF or screenshot and its
  row turns the accent colour; a panel under the tree shows its pages, size
  and whether it has a text file, with buttons for Open (also Return or ⌘↓),
  Quick Look (Space; the arrow keys then step through the files, Space or
  Esc closes it), Copy PDF, Open Text, Screenshots (the originals it was
  made from), Show in Finder, Rename, Move to… and Move to Trash
  (recoverable; ⌘⌫ too). Right-click and the **Library** menu offer the same
  list. PDFs carry a red "PDF" icon; screenshots keep the picture icon.
  Double-clicking a folder opens or closes it.
- **Two lines per file:** under each PDF or screenshot the sidebar shows when
  it was saved and its pages (or size in pixels), so two PDFs with long,
  similar names can still be told apart.
- **Names in the sidebar:** inside the folder `KKR`, the PDF
  `KKR - Portfolio 2026-12-02.pdf` is listed as *Portfolio 2026-12-02*: the
  folder already says KKR, and the room goes to the part that tells files
  apart. The panel, tooltips and Finder show the full name.
- **After a save** the new PDF is selected in the sidebar, with its folder
  opened, so it is in view and its actions are one click away.
- **Back into a PDF:** drag screenshots from the library into the list, or
  right-click a screenshot (**Add to the List**) or a folder (**Add Its
  Screenshots to the List**, in name order, which for screenshots is the
  order they were taken).
- **The text file travels with its PDF:** rename, move or trash a PDF and its
  `.md` follows. Nothing is ever overwritten; a name clash becomes `Name 2`.
- **Naming:** the file name is *folder - name date*, e.g.
  `KKR - Portfolio 2026-12-02.pdf`. The folder part is skipped when the name
  already starts with it, and both parts can be turned off in Settings. The
  name field fills itself from the **largest heading in the first
  screenshot** (read on the Mac); press the wand (⌥⌘L) to re-suggest, or just
  type. The bottom line always shows the exact file name it will save as
  (including the ` 2` it gets when that name is taken).
- **Screenshots have names too:** select a screenshot and press Return (or
  right-click → Rename). The name
  labels its page in the PDF's text and in the `.md` file (`## Page 3 — KKR
  portfolio list`), which helps Claude cite pages.

## Collect: screenshots without switching windows

With **Collect** on (toolbar, ⇧⌘K), the app adds:

- **Screenshots macOS saves as files** (⌘⇧3, ⌘⇧4, ⌘⇧5): it watches the
  folder macOS saves them to (the Desktop unless you changed it in the
  Screenshot app's Options) and adds each new one a second or two after it
  appears. With the floating thumbnail on, macOS writes the file when the
  thumbnail goes away, so it arrives about five seconds later. The file
  stays where macOS put it. Only screenshots are taken (macOS marks them),
  not other images saved to that folder, and not ones already there when
  Collect was switched on. macOS may ask once to let the app see the folder.
- **Images you copy** (⌃⇧⌘4 copies a screenshot instead of saving it).

Settings → Collect turns the first part off.

## Search

The field at the top of the sidebar (⌘F) finds PDFs by **what they say**
and PDFs, screenshots and folders by name. Type any words (`vista fund`):
every word must appear, in the name or somewhere in the PDF's text; case and
accents don't matter. Each PDF found shows the page and the words around the
first match. Click a result to select it (its actions appear in the panel
below, and it can be dragged into a chat); clear the field to go back to the
folders with it still selected. The text comes from the `.md` beside each
PDF, or from the PDF itself when it has none. Used Screenshots is left out.

## Redoing a PDF

To add a page, drop one or change the order of a PDF you already saved:
select it → **Redo PDF…** (or select its folder under Used Screenshots). Its
screenshots come back on the list in page order under their own names. Change
the list, then **Replace PDF** (⌘S) writes over the same file: same name, same
folder, no ` 2`. Its text file and its kept screenshots are replaced with it
(the old screenshots go to the Trash). **Save as New Instead** in the bottom
line keeps the PDF and saves a new file. ⌘Z undoes the Redo, putting back the
list you had.

## Used Screenshots: the originals behind each PDF

Once a PDF is saved its screenshots are no longer needed in the list or in
your folders, but they are the only way to check the PDF against what was
actually on screen. So each save stores them in the library's
`Used Screenshots` folder (the archive-box row at the bottom of the sidebar):

- **One folder per PDF**, named after it, holding the screenshots as
  `01 name.png`, `02 name.png`… in page order (a tall capture that became
  several pages is still one file).
- **A record of the PDF they made:** `used.json` (for the app) and
  `About these screenshots.md` (for you, Claude or Codex) give the PDF's
  name, where and when it was saved, and which pages each screenshot became.
- **Where they come from:** a screenshot that was filed in a library folder
  (dragged there from the list, or added to the list from there) **moves**
  to Used Screenshots: it is used, so it leaves the working folder. One that
  was only copied or pasted is written there. A file elsewhere on the Mac
  (the Desktop, Downloads) is copied and the original is left alone.
- **From a PDF to its screenshots:** select the PDF, then **Screenshots** in
  the panel (or right-click → Show Its Screenshots). **From screenshots to
  their PDF:** select the folder or one screenshot, then **Show PDF**. The
  PDF is found by its contents, so it is still found after you rename or
  move it; a screenshot's line in the panel says which pages it became.
- **Doing a PDF again:** select its folder under Used Screenshots → **Add to
  List**: the screenshots come back in page order.
- **Clearing out:** each folder (or all of Used Screenshots) can go to the
  Trash; the PDFs are untouched. To stop keeping them, turn off **Settings →
  Used screenshots**.

## What makes the PDF work well for Claude and Codex

Every PDF also carries **bookmarks**, one per screenshot under its name, so
Preview's sidebar (View → Table of Contents) and other readers can jump to a
screenshot; a tall capture's bookmark opens its first page.

| Option (bottom of the window) | Default | Why |
|---|---|---|
| Searchable text (OCR) | on | Reads each screenshot's text **on the Mac** (Apple Vision; nothing is uploaded) and lays it invisibly over the page, like a scanned PDF. The model gets exact text and numbers as well as the picture. |
| Also save text as .md | on | Writes the same text next to the PDF (`Name.md`), one section per page, with table rows joined by ` \| `. Codex's documentation mentions image attachments but not PDF reading, so give Codex the `.md` (or both). |
| Split tall captures | on | Images more than 2.5× taller than wide (scrolling captures) are cut into page-shaped slices with a small overlap; one giant page would be shrunk until its text is unreadable. iPhone and normal Mac screenshots are never split. |
| Image quality | Standard | Standard is JPEG at 85 %, full resolution: sharp text at a fraction of PNG's size. Compact is JPEG at 70 %, capped at 2400 px. Both keep a screenshot's original PNG when that is already smaller (flat UI often is), so they never make a page bigger. Lossless keeps the original pixels. |

The window warns you if a PDF runs past 100 pages (Claude looks at page
images only in PDFs of up to 100 pages) or 30 MB (the per-file cap for
claude.ai Project files).

## Install on the Mac (once)

You need Xcode, which you already have for the iOS builds. In Terminal:

```bash
cd ~
git clone https://github.com/Happydad14/screenshot-pdf.git
cd screenshot-pdf
scripts/build-app.sh --install
open "/Applications/Screenshot PDF.app"
```

To pin it to the Dock: right-click its Dock icon → Options → Keep in Dock.

**Update** after a change has been merged:

```bash
cd ~/screenshot-pdf && git pull && scripts/build-app.sh --install
```

Or just ask Claude Code on the Mac to "pull and reinstall Screenshot PDF".

*Fallback without building:* every CI run uploads `Screenshot-PDF.zip`
(Actions → the run → Artifacts). A downloaded app is quarantined, so after
unzipping run `xattr -dr com.apple.quarantine "Screenshot PDF.app"` before
opening it.

**Clipboard permission:** recent macOS versions can ask before an app reads
the clipboard on its own. ⌘V is your own action. **Collect**, though, reads
the clipboard in the background, so macOS may ask once. Choose Allow.

## Command line

The app bundle includes the same engine as a command-line tool, so Claude
Code on the Mac can build or check a PDF directly:

```bash
T="/Applications/Screenshot PDF.app/Contents/MacOS/shotpdf"
"$T" -o ~/Desktop/acme.pdf --text ~/Desktop/acme.md ~/Desktop/Screenshot*.png
"$T" --inspect ~/Desktop/acme.pdf      # page count and the text on each page
```

Options: `--title`, `--no-ocr`, `--no-split`, `--quality compact|standard|lossless`.
Folders are expanded in name order (which, for screenshots, is the order they
were taken).

## Development

Swift Package, macOS 13+. `Sources/ShotPDFCore` is the engine (loading, splitting,
OCR, PDF writing, library file operations, name suggestions),
`Sources/ScreenshotPDF` the SwiftUI app, `Sources/shotpdf` the CLI and `Tests/`
the XCTest suite.

```bash
swift test                 # unit tests, OCR and PDF output included
scripts/build-app.sh       # build/Screenshot PDF.app
scripts/smoke-test.sh      # end-to-end check of the built bundle
```

The "CI" GitHub Actions workflow runs all three on a macOS runner for every
pull request. Linux sessions (Claude Code on the web, Codex) cannot compile
Swift for macOS, so that run is the compile check. In CI the smoke test also
runs `scripts/drag-test.swift`, which drags with the real pointer (list →
folder, Finder file → folder, screenshot-thumbnail promise → library and
list, library → list and folder, reorder), then clicks and types (save one
selected row and count the PDF's pages, dismiss the Saved bar by ✕ and by
Esc, double-click a PDF, Quick Look, the used screenshots and their record,
Delete then ⌘Z, Collect from the screenshot folder, search by a word on a
page, compact rows, rename and undo, redo and replace a PDF, and the list
after a quit and relaunch) and checks the results; locally it
runs only with `DRAG_TEST=1`, since it repoints the app at a test library.

Drag and drop lives in AppKit (`LibraryOutline` is an NSOutlineView,
`ShotTable` an NSTableView). SwiftUI's `List` doesn't reliably take drops on
its rows on macOS, which is why the first library build bounced screenshots
dropped on a folder.
