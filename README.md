# Screenshot PDF

A small Mac app that turns any number of screenshots into **one PDF**, in the
order you choose, ready to hand to Claude Code or Codex. It gets around the
per-message image cap (claude.ai takes 20 images per message) by sending one
file instead of many images.

- **Add screenshots any way you like:** ⌘V (one image, or many files copied in
  Finder), drag and drop (files, a folder, or the floating thumbnail right
  after a screenshot), **Add Files…**, drop images on the Dock icon, or
  **Collect**: switch it on, then press **⌃⇧⌘4** as often as you like. Every
  screenshot you copy lands in the list without you switching windows.
- **Reorder** by dragging rows. **Delete** removes the selected rows,
  double-click previews one, and exact duplicates are skipped.
- **Name it and file it:** pick a folder in the **Library** sidebar, type a
  name (or let the app suggest one), press **⌘S**. The PDF lands in that
  folder, e.g. `KKR/KKR - Portfolio 2026-12-02.pdf`. Then **drag it** from the
  sidebar (or the green bar) into a Claude or Codex window, or **Copy PDF**
  and paste. **⇧⌘S** saves anywhere else through the usual dialog.

## Library: folders and names

The sidebar is a real folder on disk, by default
`~/Documents/Screenshot PDFs` (change it in **Settings, ⌘,**), so Finder,
Claude Code and Codex see exactly what the app shows.

- **Folders:** make as many as you like, nested (e.g. `Sponsors/KKR`,
  `Companies/Acme`, `Conferences/GGC 2026`). Use **⇧⌘N**, the folder button
  under the sidebar, or right-click → New Folder Inside.
- **Filing:** drag PDFs (or whole folders) onto a folder to move them. A PDF
  dragged in from Finder (e.g. from Downloads) is copied in. Right-click for
  Open, Copy PDF, Open Text File, Show in Finder, Rename and Move to Trash
  (recoverable). Double-click opens a PDF.
- **The text file travels with its PDF:** rename, move or trash a PDF and its
  `.md` follows. Nothing is ever overwritten; a name clash becomes `Name 2`.
- **Naming:** the file name is *folder - name date*, e.g.
  `KKR - Portfolio 2026-12-02.pdf`. The folder part is skipped when the name
  already starts with it, and both parts can be turned off in Settings. The
  name field fills itself from the **largest heading in the first
  screenshot** (read on the Mac); press the wand (⌥⌘L) to re-suggest, or just
  type. The bottom line always shows the exact file name it will save as.
- **Screenshots have names too:** right-click a screenshot → Rename. The name
  labels its page in the PDF's text and in the `.md` file (`## Page 3 — KKR
  portfolio list`), which helps Claude cite pages.

## What makes the PDF work well for Claude and Codex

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
Swift for macOS, so that run is the compile check.
