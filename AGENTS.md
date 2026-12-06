# Agent instructions (Claude Code and Codex)

(`CLAUDE.md` says the same; keep them in step.)

## What this is

Screenshot PDF is a small native Mac app (SwiftUI, Swift Package, macOS 13+)
that collects screenshots and saves them as one searchable PDF, plus an
optional Markdown file of the recognised text, for Bryan to hand to Claude
Code or Codex. Bryan uses the PDF to feed his coverage desk app
(`Happydad14/pe-portfolio-viewer`). Read `README.md` for features and
install, and `HANDOFF.md` for the latest state.

- `Sources/ShotPDFCore/`: the engine. `ImageLoading` (decode, EXIF rotation,
  thumbnails, digest), `PageSplitter` (tall captures → page slices),
  `TextRecognition` (Apple Vision OCR, reading order), `PDFComposer` (parallel
  prepare, then pages written in order, invisible text layer, Markdown),
  `Library` (the folder tree: scan, create, rename, move, copy in, trash;
  a PDF's `.md` always travels with it; never overwrites),
  `NameSuggester` (largest real-word OCR line → name), `BatchSelection`
  (which rows a save takes: the selected ones, or all), `UsedShots` (the
  "Used Screenshots" storage: one folder per PDF with its original
  screenshots and `used.json`, the record of the PDF they made),
  `SessionStore` (the list between launches), `ScreenshotWatch` (new
  screenshots in macOS's screenshot folder, for Collect) and `LibrarySearch`
  (names and PDF text).
- `Sources/ScreenshotPDF/`: the app. `ShotStore` (the batch, ⌘V key monitor,
  Collect clipboard and screenshot-folder polling, naming, save, undo, the
  saved session, redoing a PDF), `ShotTable` (the list, an
  NSTableView), `LibraryStore` + `LibraryOutline` (the sidebar tree, an
  NSOutlineView) + `LibraryActions` (the one list of actions behind both the
  right-click menu and the action panel under the tree; the red PDF icon;
  Quick Look) + `LibrarySidebar` (search field and results, the empty-library
  hint, prompts, footer and Settings),
  `PasteboardReader` (clipboard and `DropReader`: files, promised files,
  image bytes), `ContentView`.
- `Sources/shotpdf/`: the CLI twin (`-o`, `--inspect`).
- `scripts/build-app.sh [--install]`: builds and ad-hoc signs
  `build/Screenshot PDF.app` and stamps the commit into Info.plist (shown in
  the window footer).
- `scripts/drag-test.swift`: real-pointer drag-and-drop checks, then clicks
  and keys (save the selection, dismiss the Saved bar, double-click a PDF,
  Quick Look, used screenshots, undo, Collect, search, compact rows, rename,
  redo and replace a PDF, the list after a relaunch), run by
  `smoke-test.sh` in CI. **Read the screenshots it uploads** (`build/smoke/
  drag-*.png` in the run's artifact) before merging a change to the window:
  the checks say a control exists, the pictures say whether it is usable.

## Rules

- **No secrets, no network.** Everything, OCR included, runs on the Mac.
  Screenshots and their text are CRM-adjacent content: never commit sample
  screenshots or generated PDFs.
- **There is no over-the-air update.** A merge changes nothing on the Mac until
  Bryan rebuilds. In the handoff, say **REBUILD ON THE MAC**:
  `cd ~/screenshot-pdf && git pull && scripts/build-app.sh --install`
  (adjust the path to wherever the clone lives).
- **CI is the compile check.** Linux sessions cannot build this. Open a PR, wait
  for the "CI" workflow (macOS runner: tests, app build, smoke test) to be
  green, then **merge it yourself** (squash, trailer kept). Bryan does not
  review PRs. Never merge on red. macOS minutes are expensive, so do not add
  push triggers.
- **Drag and drop stays in AppKit** (NSTableView/NSOutlineView). SwiftUI's
  `List` doesn't reliably accept drops on its rows on macOS (the first library
  build bounced every drop on a folder). Any drag change must keep
  `scripts/drag-test.swift` green in CI, and a new kind of drag gets a step
  there.
- **Never schedule recurring check-ins or PR-watch wake-ups.** One check of the
  CI run, then stop.
- **A behaviour Bryan can see gets a step in `scripts/drag-test.swift`.** The
  first builds shipped controls nobody had clicked; the test is what stands
  in for that. Walk the whole flow (add → select → save → find it → start
  again) when a change touches any part of it.
- **Nothing on the list may be lost silently.** A copied screenshot exists
  nowhere else: list changes go through `ShotStore.undoable`, the list is
  written to the session folder as it changes, and saved screenshots go to
  `Used Screenshots`.
- End every commit message with the model trailer:
  `Co-Authored-By: <agent/model name> <noreply@anthropic.com>` (Codex: its own).

## Verify

```bash
swift test && scripts/build-app.sh && scripts/smoke-test.sh   # on a Mac or in CI
```
