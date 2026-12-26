#!/bin/zsh
# Installs a cloud build: downloads the app from the newest green run (or the run id given), signs it with the
# Developer ID (so macOS keeps its permissions across updates), backs up the installed copy, puts the new one in
# /Applications and opens it. No compiling on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=B0xfan/lifeworld-capture-pro
RUN="${1:-$(gh run list -R $REPO --workflow build.yml --status success --limit 1 --json databaseId -q '.[0].databaseId')}"
[[ -n "$RUN" ]] || { echo "No green cloud build found."; exit 1; }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
gh run download "$RUN" -R $REPO -n CapturePro -D "$WORK"
ditto -x -k "$WORK/CapturePro.zip" "$WORK"
SRC="$WORK/LifeWorld Capture Pro.app"
DST="/Applications/LifeWorld Capture Pro.app"
ID=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
[[ -n "$ID" ]] || { echo "No Developer ID Application identity in the keychain."; exit 1; }
codesign --force --options runtime --timestamp --entitlements App/CapturePro.entitlements -s "$ID" "$SRC"
codesign --verify --strict "$SRC"
if pgrep -x CapturePro >/dev/null; then
    pkill -TERM -x CapturePro
    for _ in {1..10}; do pgrep -x CapturePro >/dev/null || break; sleep 1; done
    ! pgrep -x CapturePro >/dev/null || { echo "The old copy did not quit."; exit 1; }
fi
if [[ -d "$DST" ]]; then
    BK="$HOME/Backups/lifeworld-capture-pro/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$BK"; ditto "$DST" "$BK/$(basename "$DST")"; echo "Backed up the installed copy to $BK"
fi
STAGE="/Applications/.capturepro-install"  # hidden folder: a failed copy must not leave /Applications without the app
rm -rf "$STAGE"; mkdir "$STAGE"
ditto "$SRC" "$STAGE/$(basename "$DST")"
rm -rf "$DST"
mv "$STAGE/$(basename "$DST")" "$DST"; rmdir "$STAGE"
open "$DST"
echo "Installed: $DST (cloud run $RUN)"
