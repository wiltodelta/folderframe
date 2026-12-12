#!/bin/bash
# Generates the synthetic MKV fixtures (scripts/make-fixtures.sh) and runs the XCUITest
# playback suite on a disposable headless Simulator. First boot of a fresh device can take
# minutes, so run it detached.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNNER="${IOS_UI_RUNNER:-$HOME/Documents/GitHub/claude-config/bin/ios-ui-test.py}"
FIXTURES="$(mktemp -d "${TMPDIR:-/tmp}/folderframe-fixtures.XXXXXXXX")"
trap 'rm -rf "$FIXTURES"' EXIT

"$ROOT/scripts/fetch-vlckit.sh"
"$ROOT/scripts/make-fixtures.sh" "$FIXTURES"
# An unreadable "movie" for the failure test; kept out of make-fixtures.sh, whose set is also the
# App Review sample.
head -c 200000 /dev/urandom > "$FIXTURES/Movies/Broken Reel (2020).mkv"

# xcodebuild hands TEST_RUNNER_-prefixed variables to the UI test process without the prefix.
export TEST_RUNNER_FOLDERFRAME_FIXTURES="$FIXTURES"
# The runner prints its evidence folder; extra arguments such as --out pass through.
uv run --python 3.14 "$RUNNER" --project "$ROOT/Folderframe.xcodeproj" --scheme Folderframe \
  --device-type com.apple.CoreSimulator.SimDeviceType.iPhone-17 \
  --only-testing FolderframeUITests "$@"
