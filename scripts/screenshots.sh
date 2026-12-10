#!/bin/bash
# Takes the README screenshots from demo data. Needs build/Seatswap.app (scripts/build-app.sh).
# Usage: scripts/screenshots.sh <out dir>
set -euo pipefail
cd "$(dirname "$0")/.."

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "Usage: scripts/screenshots.sh <out dir>" >&2
  exit 2
fi
OUT="$1"
APP="build/Seatswap.app"
[ -d "$APP" ] || { echo "$APP not found. Run scripts/build-app.sh first." >&2; exit 1; }
mkdir -p "$OUT"

DEMO="$(mktemp -d)/demo"
trap 'rm -rf "$(dirname "$DEMO")"' EXIT
swift run seatswap-demo-data "$DEMO" >/dev/null

# Prints the id of the first on-screen window owned by Seatswap, or nothing.
WINDOW_SNIPPET='
import CoreGraphics
let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
for w in list where (w[kCGWindowOwnerName as String] as? String) == "Seatswap" && (w[kCGWindowLayer as String] as? Int) == 0 {
    if let n = w[kCGWindowNumber as String] as? Int { print(n); break }
}'

window_id() { swift -e "$WINDOW_SNIPPET" 2>/dev/null || true; }

shoot() { # <screen> <file>
  local screen="$1" file="$2" id=""
  open -n "$APP" --args --demo "$DEMO" --demo-screen "$screen"
  for _ in $(seq 1 40); do
    id="$(window_id)"
    [ -n "$id" ] && break
    sleep 0.5
  done
  [ -n "$id" ] || { echo "No Seatswap window appeared for '$screen'." >&2; exit 1; }
  sleep 3  # let the lists and the sheet finish loading
  id="$(window_id)"
  screencapture -o -l "$id" "$OUT/$file"
  osascript -e 'tell application "Seatswap" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do
    pgrep -x Seatswap >/dev/null || break
    sleep 0.5
  done
  echo "$OUT/$file"
}

shoot accounts accounts.png
shoot copy copy-sessions.png
shoot progress copy-progress.png
shoot new new-claude.png
