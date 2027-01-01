#!/usr/bin/env bash
# Two-tier quality gate for Folderframe (iOS).
# Modes:
#   ./maintain.sh            fast commit gate (swift-format, release-script tests, simulator unit tests)
#   ./maintain.sh --release  full release gate (or GATE_RELEASE=1): adds generic iOS Release build

set -euo pipefail
cd "$(dirname "$0")"

MODE="commit"
for arg in "$@"; do
  case "$arg" in
    --release) MODE="release" ;;
    *) echo "usage: $0 [--release]" >&2; exit 2 ;;
  esac
done
if [ "${GATE_RELEASE:-0}" = "1" ] || [ "$MODE" = "release" ]; then
  MODE="release"
  export GATE_RELEASE=1
fi

XCODE_JOBS="${XCODE_JOBS:-4}"

xcrun swift-format lint --strict --recursive Folderframe FolderframeTests FolderframeUITests
uv run --script scripts/test_asc.py
uv run --script scripts/test_publish_release.py

if [ ! -d Vendor/MobileVLCKit.xcframework ]; then
  scripts/fetch-vlckit.sh
fi

run_in_gate_slot() {
  if [ -x "$HOME/.claude/bin/gate-slot.py" ]; then
    "$HOME/.claude/bin/gate-slot.py" gate -- "$@"
  else
    "$@"
  fi
}

run_in_sim_slot() {
  if [ -x "$HOME/.claude/bin/gate-slot.py" ]; then
    "$HOME/.claude/bin/gate-slot.py" gate browser -- "$@"
  else
    "$@"
  fi
}

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
ios = sorted((k for k in devices if ".iOS-" in k), reverse=True)
iphones = [d for k in ios for d in devices[k] if d["name"].startswith("iPhone")]
chosen = next((d for d in iphones if d["name"] == "iPhone 17"), None) or next((d for d in iphones if "Duo" not in d["name"]), iphones[0])
print(chosen["udid"])')
echo "Simulator: $UDID"
run_in_sim_slot xcodebuild test -project Folderframe.xcodeproj -scheme Folderframe \
  -destination "platform=iOS Simulator,id=$UDID" \
  -jobs "$XCODE_JOBS" \
  -parallel-testing-enabled NO \
  -maximum-concurrent-test-simulator-destinations 1 \
  -only-testing:FolderframeTests CODE_SIGNING_ALLOWED=NO

if [ "$MODE" = "release" ]; then
  run_in_gate_slot xcodebuild build -project Folderframe.xcodeproj -scheme Folderframe \
    -configuration Release -destination 'generic/platform=iOS' \
    -jobs "$XCODE_JOBS" \
    CODE_SIGNING_ALLOWED=NO
else
  echo "Skipping generic iOS Release build (use --release or GATE_RELEASE=1)"
fi
