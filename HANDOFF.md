# Handoff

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
