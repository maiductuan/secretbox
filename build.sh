#!/bin/sh
# Build SecretBox.app. Requires Xcode Command Line Tools: xcode-select --install
set -eu
cd "$(dirname "$0")"
APP=SecretBox.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Some Command Line Tools installs keep a stale module.modulemap that redeclares
# bridging.modulemap. Hide it with a temporary overlay; system files are not touched.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
INC="$(xcode-select -p)/usr/include/swift"
set --
if [ -f "$INC/module.modulemap" ] && [ -f "$INC/bridging.modulemap" ]; then
  : > "$TMP/empty"
  printf '{"version":0,"roots":[{"type":"file","name":"%s","external-contents":"%s"}]}' \
    "$INC/module.modulemap" "$TMP/empty" > "$TMP/overlay.yaml"
  set -- -vfsoverlay "$TMP/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$TMP/overlay.yaml"
fi
swiftc "$@" -module-cache-path "$TMP/cache" -Osize app/*.swift -o "$APP/Contents/MacOS/SecretBox"
strip "$APP/Contents/MacOS/SecretBox"
swiftc "$@" -module-cache-path "$TMP/cache" icon/icon.swift -o "$TMP/icon"
"$TMP/icon" "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp secretbox.py "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>SecretBox</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>local.secretbox</string>
  <key>CFBundleExecutable</key><string>SecretBox</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Xong: $PWD/$APP ($(du -sh "$APP" | cut -f1))"
