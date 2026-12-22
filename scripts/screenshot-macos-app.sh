#!/bin/zsh
# Launches the built Mac app with the example photo in its library and saves a
# screenshot of its window (with its shadow trimmed off). Used by CI as a launch check:
# fails if the app exits instead of showing its window.
#
#   scripts/screenshot-macos-app.sh [out-dir]   (default: screenshots)
#
# Build the app first: scripts/build-macos-app.sh
set -euo pipefail

ROOT=${0:A:h:h}
OUT=${1:-screenshots}
APP="$ROOT/dist/Wrist Camera Connect.app"
[[ -d "$APP" ]] || { echo "No app at $APP. Build it first: scripts/build-macos-app.sh"; exit 1; }

# One download run holding the example recording from docs/examples.
RUN="$HOME/Pictures/Wrist Camera Connect/20261219-120000"
mkdir -p "$RUN" "$OUT"
cp "$ROOT/docs/examples/atv-record.bin" "$RUN/dump.bin"

open "$APP"
trap 'pkill -x WristCameraConnect || true' EXIT

# Find the app's main window: the largest normal-level window it owns.
window_id() {
  swift - <<'SWIFT' 2>/dev/null
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = list.filter { ($0[kCGWindowOwnerName as String] as? String) == "WristCameraConnect"
    || ($0[kCGWindowOwnerName as String] as? String) == "Wrist Camera Connect" }
    .filter { ($0[kCGWindowLayer as String] as? Int) == 0 }
func area(_ w: [String: Any]) -> Double {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (b["Width"] ?? 0) * (b["Height"] ?? 0)
}
if let best = mine.max(by: { area($0) < area($1) }), let id = best[kCGWindowNumber as String] as? Int {
    print(id)
}
SWIFT
}

ID=""
for _ in {1..40}; do
  pgrep -x WristCameraConnect >/dev/null || { echo "The app exited on launch"; exit 1; }
  ID=$(window_id || true)
  [[ -n "$ID" ]] && break
  sleep 0.5
done
[[ -n "$ID" ]] || { echo "The app showed no window"; exit 1; }

# Let the library load and the photo appear, then bring the window to the front.
osascript -e 'tell application "Wrist Camera Connect" to activate' || true
sleep 3
PNG="$OUT/wrist-camera-connect-macos.png"
screencapture -x -o -l"$ID" "$PNG"
[[ -s "$PNG" ]] || { echo "screencapture saved nothing"; exit 1; }
sips -g pixelWidth -g pixelHeight "$PNG"

# Artifacts can't always be downloaded, so the image also goes in the log.
echo "::group::screenshot-png-base64"
echo "screenshot-png-base64:"
base64 -i "$PNG"
echo "::endgroup::"
