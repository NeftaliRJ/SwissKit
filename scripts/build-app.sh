#!/bin/zsh
# Builds SwissKit.app into ./build. Usage: scripts/build-app.sh [--open]
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/SwissKit.app
# Builds for this Mac's architecture (override with ARCH=arm64|x86_64); whole-module optimization;
# dead code stripped by the linker (Package.swift).
ARCH=${ARCH:-$(uname -m)}
swift build -c release --arch "$ARCH"
BIN=$(swift build -c release --arch "$ARCH" --show-bin-path)/SwissKit

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SwissKit"
# Drop local symbols: smaller binary, nothing needed at runtime.
strip -x "$APP/Contents/MacOS/SwissKit"

# Icon
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
[[ -f build/icon-1024.png && build/icon-1024.png -nt scripts/make-icon.swift ]] || swift scripts/make-icon.swift build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Localizations (English base + Spanish). SwiftUI looks strings up in the main bundle.
cp -R Localization/*.lproj "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SwissKit</string>
  <key>CFBundleDisplayName</key><string>SwissKit</string>
  <key>CFBundleIdentifier</key><string>io.github.neftalirj.swisskit</string>
  <key>CFBundleExecutable</key><string>SwissKit</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>es</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Hardened runtime: blocks DYLD_* injection, unsigned libraries and debugger attachment.
# No entitlements are requested (no JIT, no network server, no unsigned memory).
codesign --force --sign - --options runtime --timestamp=none "$APP" >/dev/null
codesign --verify --strict "$APP"

echo "✓ $APP"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
