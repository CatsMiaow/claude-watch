#!/bin/sh
# Builds build/ClaudeWatch.app: release build for Apple silicon and Intel, ad-hoc signed.
set -eu
cd "$(dirname "$0")"

APP=build/ClaudeWatch.app
ICONSET=build/AppIcon.iconset
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ICONSET"

set -- -c release --arch arm64 --arch x86_64 --product ClaudeWatch
swift build "$@"
cp "$(swift build "$@" --show-bin-path)/ClaudeWatch" "$APP/Contents/MacOS/ClaudeWatch"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"

for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "built $APP"
