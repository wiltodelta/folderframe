#!/bin/bash
# Captures the App Store screens from the running app, one folder of PNG files per language:
#   scripts/capture-store.sh OUTPUT_FOLDER [LANGUAGE ...]
# Uses a disposable 1320x2868 Simulator, original art and a prefilled catalog, never TMDB.
# scripts/store-frames.py then sets the screens into the store frames.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
shift
[ $# -gt 0 ] || set -- en-US ru
WORK="$(mktemp -d "${TMPDIR:-/tmp}/folderframe-store.XXXXXXXX")"
DEVICE=""
cleanup() {
  [ -z "$DEVICE" ] || xcrun simctl delete "$DEVICE" || true
  rm -rf "$WORK"
}
trap cleanup EXIT

"$ROOT/scripts/fetch-vlckit.sh"
uv run "$ROOT/scripts/make-story.py" "$WORK/story" "$@"

DEVICE="$(xcrun simctl create "Folderframe store $$" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max)"
# Any token selects the TMDB catalog; the prefilled entries are fresh, so nothing is requested.
build=(-project "$ROOT/Folderframe.xcodeproj" -scheme Folderframe
  -destination "id=$DEVICE" -derivedDataPath "${DERIVED_DATA:-$WORK/derived}" -quiet)
xcodebuild build-for-testing "${build[@]}" TMDB_READ_TOKEN=story ONLY_ACTIVE_ARCH=YES

xcrun simctl bootstatus "$DEVICE" -b >/dev/null
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState discharging \
  --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName ""

for language in "$@"; do
  xcrun simctl uninstall "$DEVICE" com.wiltodelta.folderframe || true
  mkdir -p "$OUT/$language"
  rm -f "$WORK/story/request"
  TEST_RUNNER_FOLDERFRAME_STORY="$WORK/story" TEST_RUNNER_FOLDERFRAME_LANGUAGE="$language" \
    xcodebuild test-without-building "${build[@]}" -resultBundlePath "$WORK/$language.xcresult" \
    -only-testing:FolderframeUITests/FolderframeUITests/testStoreStory &
  test=$!
  # The test asks for each screen and appearance change, and waits until the request is gone.
  while kill -0 "$test" 2>/dev/null; do
    if [ -f "$WORK/story/request" ]; then
      read -r action value < "$WORK/story/request"
      case "$action" in
        shot) xcrun simctl io "$DEVICE" screenshot "$OUT/$language/$value.png" 2>/dev/null ;;
        appearance) xcrun simctl ui "$DEVICE" appearance "$value" ;;
      esac
      rm "$WORK/story/request"
    fi
    sleep 0.2
  done
  wait "$test" || {
    rm -rf "$OUT/failed.xcresult"
    mv "$WORK/$language.xcresult" "$OUT/failed.xcresult"
    echo "Capture failed for $language: open $OUT/failed.xcresult" >&2
    exit 1
  }
done
