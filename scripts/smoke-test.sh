#!/usr/bin/env bash
# End-to-end check of the built app bundle (CI runs it after build-app.sh):
# the bundled command-line tool turns two images (one a tall "scrolling
# capture") into a PDF and a text file, then the app is launched with the same
# images and a screenshot of its window is saved for review.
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
