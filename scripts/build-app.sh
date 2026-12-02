#!/usr/bin/env bash
# Builds "Screenshot PDF.app" from source on a Mac, signs it ad hoc, and with
# --install replaces /Applications/Screenshot PDF.app.
#
#   scripts/build-app.sh             # build into ./build
#   scripts/build-app.sh --install   # build and install
#
# Needs Xcode or the Command Line Tools (Swift 5.9 or later). A locally built
# app carries no quarantine flag, so Gatekeeper opens it without a prompt.
set -euo pipefail
cd "$(dirname "$0")/.."

install=0
for arg in "$@"; do
  case "$arg" in
    --install) install=1 ;;
    *) echo "usage: scripts/build-app.sh [--install]" >&2; exit 2 ;;
  esac
done

swift build -c release
bin="$(swift build -c release --show-bin-path)"

app="build/Screenshot PDF.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/ScreenshotPDF" "$app/Contents/MacOS/ScreenshotPDF"
cp "$bin/shotpdf" "$app/Contents/MacOS/shotpdf"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

# Build provenance, shown at the bottom of the window.
commit="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then commit="$commit+changes"; fi
build_number="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
plist="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$plist"
/usr/libexec/PlistBuddy -c "Add :ScreenshotPDFCommit string $commit" "$plist"
/usr/libexec/PlistBuddy -c "Add :ScreenshotPDFBuiltAt string $(date '+%Y-%m-%d %H:%M')" "$plist"

codesign --force --sign - "$app/Contents/MacOS/shotpdf"
codesign --force --sign - "$app"
echo "Built $app ($commit)"

if [ "$install" = 1 ]; then
  pkill -x ScreenshotPDF 2>/dev/null && sleep 1 || true
  rm -rf "/Applications/Screenshot PDF.app"
  ditto "$app" "/Applications/Screenshot PDF.app"
  echo "Installed /Applications/Screenshot PDF.app"
fi
