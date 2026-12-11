#!/bin/bash
# Writes synthetic videos into the given folder: three H.264 + AAC episodes of "Night Signal"
# with a sidecar .srt for the first, and an HEVC + AC-3 film. The UI tests play them, and the
# same set, zipped, is the App Review sample. Needs ffmpeg.
set -euo pipefail

OUT="${1:?Usage: scripts/make-fixtures.sh <folder>}"
command -v ffmpeg >/dev/null || { echo "ffmpeg is required for the video fixtures" >&2; exit 1; }

SEASON="$OUT/Shows/Night Signal/Season 1"
mkdir -p "$SEASON" "$OUT/Movies"
for episode in 1 2 3; do
  ffmpeg -loglevel error -y \
    -f lavfi -i "testsrc2=size=1280x720:rate=24:duration=40" \
    -f lavfi -i "sine=frequency=$((300 + episode * 100)):duration=40" \
    -c:v libx264 -preset ultrafast -c:a aac -shortest \
    "$SEASON/Night.Signal.S01E0$episode.1080p.WEB-DL.mkv"
done
printf '1\n00:00:01,000 --> 00:00:30,000\nSynthetic subtitle line\n' \
  > "$SEASON/Night.Signal.S01E01.1080p.WEB-DL.en.srt"
ffmpeg -loglevel error -y \
  -f lavfi -i "smptebars=size=1280x720:rate=24:duration=20" \
  -f lavfi -i "sine=frequency=440:duration=20" \
  -c:v libx265 -preset ultrafast -tag:v hvc1 -c:a ac3 \
  "$OUT/Movies/Test Pattern (2024).mkv"
