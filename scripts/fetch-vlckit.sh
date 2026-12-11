#!/bin/bash
# Downloads the pinned MobileVLCKit release from VideoLAN into Vendor/, verifying its SHA-256.
# The xcframework is too large for git, so every checkout and CI run fetches it once.
# Version and checksum come from the official CocoaPods spec (cdn.cocoapods.org, MobileVLCKit).
set -euo pipefail

VERSION="3.7.5"
URL="https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-${VERSION}-a213fd11-6de05adc.tar.xz"
SHA256="a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
STAMP="$VENDOR/MobileVLCKit.version"

if [[ -f "$STAMP" && "$(cat "$STAMP")" == "$VERSION arm64" && -d "$VENDOR/MobileVLCKit.xcframework" ]]; then
  echo "MobileVLCKit $VERSION already present"
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/folderframe-vlckit.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

echo "Downloading MobileVLCKit $VERSION"
curl --fail --location --retry 3 --silent --show-error --output "$WORK/vlckit.tar.xz" "$URL"
echo "$SHA256  $WORK/vlckit.tar.xz" | shasum -a 256 --check --status || {
  echo "Checksum mismatch for $URL" >&2
  exit 1
}
tar -xf "$WORK/vlckit.tar.xz" -C "$WORK"
FRAMEWORK="$(find "$WORK" -type d -name MobileVLCKit.xcframework -prune | head -1)"
[[ -n "$FRAMEWORK" ]] || { echo "MobileVLCKit.xcframework not found in the archive" >&2; exit 1; }

# The device slice also carries armv7 and armv7s, which iOS 17 never runs; keeping only arm64
# saves about a third of the app's size. Xcode re-signs the framework when it embeds it.
DEVICE="$FRAMEWORK/ios-arm64_armv7_armv7s/MobileVLCKit.framework/MobileVLCKit"
[[ -f "$DEVICE" ]] || { echo "Unexpected device slice layout in MobileVLCKit $VERSION" >&2; exit 1; }
lipo "$DEVICE" -thin arm64 -output "$WORK/MobileVLCKit-arm64"
mv "$WORK/MobileVLCKit-arm64" "$DEVICE"
rm -rf "$(dirname "$DEVICE")/_CodeSignature"
python3 - "$FRAMEWORK/Info.plist" <<'PY'
import plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f:
    info = plistlib.load(f)
device = [lib for lib in info["AvailableLibraries"] if lib["LibraryIdentifier"] == "ios-arm64_armv7_armv7s"]
if len(device) != 1:
    sys.exit("MobileVLCKit Info.plist has no single device library")
device[0]["SupportedArchitectures"] = ["arm64"]
with open(path, "wb") as f:
    plistlib.dump(info, f)
PY

mkdir -p "$VENDOR"
rm -rf "$VENDOR/MobileVLCKit.xcframework"
mv "$FRAMEWORK" "$VENDOR/MobileVLCKit.xcframework"
LICENSE_FILE="$(find "$WORK" -name COPYING.txt | head -1)"
[[ -n "$LICENSE_FILE" ]] && cp "$LICENSE_FILE" "$VENDOR/MobileVLCKit-COPYING.txt"
echo "$VERSION arm64" > "$STAMP"
echo "MobileVLCKit $VERSION installed in Vendor/"
