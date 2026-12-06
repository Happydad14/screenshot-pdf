#!/usr/bin/env bash
# End-to-end check of the built app bundle (CI runs it after build-app.sh):
# the bundled command-line tool turns two images (one a tall "scrolling
# capture") into a PDF and a text file, then the app is launched with the same
# images and a screenshot of its window is saved for review. In CI it then
# runs scripts/drag-test.swift: real pointer drags between the list, the
# library sidebar and stand-ins for Finder and the screenshot thumbnail.
set -euo pipefail
cd "$(dirname "$0")/.."

app="build/Screenshot PDF.app"
cli="$app/Contents/MacOS/shotpdf"
out="build/smoke"
rm -rf "$out"
mkdir -p "$out"

swift scripts/make-fixture.swift "$out/01-company.png" 1600 1000 "Smoke test ALPHA portfolio company"
swift scripts/make-fixture.swift "$out/02-scrolling.png" 1000 5200 "Smoke test BRAVO top of page" "CHARLIE bottom of page"

"$cli" -o "$out/smoke.pdf" --text "$out/smoke.md" "$out/01-company.png" "$out/02-scrolling.png"
"$cli" --inspect "$out/smoke.pdf" | tee "$out/inspect.txt"

pages="$(sed -n 's/^pages: //p' "$out/inspect.txt")"
test "$pages" -ge 4 || { echo "expected at least 4 pages (1 + a split tall capture), got $pages"; exit 1; }
grep -qi "ALPHA" "$out/inspect.txt"
grep -qi "BRAVO" "$out/inspect.txt"
grep -qi "CHARLIE" "$out/inspect.txt"
grep -q "^## Page 1 — 01-company.png" "$out/smoke.md"
echo "CLI smoke test passed: $pages pages"

# The app keeps its list between launches (Application Support). Point it at
# a throwaway folder for the test, so these images never join a real list.
domain=io.github.happydad14.screenshot-pdf
previous_session="$(defaults read "$domain" sessionPath 2>/dev/null || true)"
restore_session() {
  if [ -n "$previous_session" ]; then
    defaults write "$domain" sessionPath "$previous_session"
  else
    defaults delete "$domain" sessionPath 2>/dev/null || true
  fi
}
trap restore_session EXIT
defaults write "$domain" sessionPath "$PWD/$out/session"

# Launch the real app with the same images (as "Open With" would) and keep a
# picture of the window. Best effort: a runner without a screen session still
# passes as long as the app stays up.
open -a "$PWD/$app" "$out/01-company.png" "$out/02-scrolling.png"
sleep 8
if ! pgrep -x ScreenshotPDF >/dev/null; then
  echo "the app quit or crashed on launch"
  exit 1
fi
screencapture -x "$out/window.png" || echo "screencapture unavailable on this runner"
pkill -x ScreenshotPDF || true
echo "App launched and stayed up"

# Drag and drop with the real pointer: list → folder, Finder-style file →
# folder, a promised file (what the floating screenshot thumbnail sends) →
# library and list, library → list, library → folder, and reordering; then
# saving a selection, dismissing the Saved bar and selecting a PDF. CI only
# (or DRAG_TEST=1): it points the app at a throwaway library and moves the
# mouse. It needs the Accessibility permission and prints SKIP without it.
if [ "${CI:-}" = "true" ] || [ "${DRAG_TEST:-}" = "1" ]; then
  swift scripts/make-fixture.swift "$out/03-promise.png" 1200 800 "Promised DELTA screenshot"
  swift scripts/make-fixture.swift "$out/04-file.png" 1200 800 "Finder ECHO screenshot"
  swift scripts/make-fixture.swift "$out/05-promise.png" 1200 800 "Promised FOXTROT screenshot"
  swift scripts/make-fixture.swift "$out/06-collect.png" 1200 800 "Collected GOLF screenshot"
  # Collect watches the folder macOS saves screenshots to; give the test its own.
  mkdir -p "$out/shots"
  previous_shots="$(defaults read "$domain" screenshotFolderPath 2>/dev/null || true)"
  defaults write "$domain" screenshotFolderPath "$PWD/$out/shots"
  lib="$PWD/$out/library"
  mkdir -p "$lib/KKR" "$lib/Vista"
  previous="$(defaults read "$domain" libraryPath 2>/dev/null || true)"
  defaults write "$domain" libraryPath "$lib"
  swiftc -O scripts/drag-test.swift -o build/drag-test
  status=0
  # First, an empty library: the window must fit the screen and say how to start.
  mkdir -p "$out/empty-library"
  defaults write "$domain" libraryPath "$PWD/$out/empty-library"
  open -a "$PWD/$app"
  sleep 6
  build/drag-test --fits x "$PWD/$out" || status=$?
  pkill -x ScreenshotPDF || true
  sleep 2
  defaults write "$domain" libraryPath "$lib"
  open -a "$PWD/$app" "$out/01-company.png" "$out/02-scrolling.png"
  sleep 6
  build/drag-test "$lib" "$PWD/$out" "$PWD/$out" || status=1
  echo "What the app decided (unified log):"
  log show --last 5m --style compact \
    --predicate 'subsystem == "io.github.happydad14.screenshot-pdf"' 2>/dev/null | tail -60 || true
  pkill -x ScreenshotPDF || true
  # The list survives a quit: reopen with nothing and count its rows.
  if [ "$status" = 0 ]; then
    sleep 2
    open -a "$PWD/$app"
    sleep 6
    build/drag-test --rows 5 "$PWD/$out" || status=$?
    pkill -x ScreenshotPDF || true
  fi
  if [ -n "$previous_shots" ]; then
    defaults write "$domain" screenshotFolderPath "$previous_shots"
  else
    defaults delete "$domain" screenshotFolderPath 2>/dev/null || true
  fi
  if [ -n "$previous" ]; then
    defaults write "$domain" libraryPath "$previous"
  else
    defaults delete "$domain" libraryPath 2>/dev/null || true
  fi
  echo "Test library afterwards:"
  (cd "$lib" && find . -print | sort)
  exit "$status"
fi
