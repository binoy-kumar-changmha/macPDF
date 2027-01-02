#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> Building MacPDF (release, arm64)..."
swift build --build-system native -c release --arch arm64
BIN_PATH="$(swift build --build-system native -c release --arch arm64 --show-bin-path)/MacPDF"

if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: Binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling MacPDF.app bundle..."
rm -rf dist build/icon
mkdir -p dist/MacPDF.app/Contents/MacOS
mkdir -p dist/MacPDF.app/Contents/Resources
mkdir -p build/icon/AppIcon.iconset

cp "$BIN_PATH" dist/MacPDF.app/Contents/MacOS/MacPDF
chmod +x dist/MacPDF.app/Contents/MacOS/MacPDF
cp packaging/Info.plist dist/MacPDF.app/Contents/Info.plist

echo "==> Generating AppIcon.icns..."
ICON_PNG="build/icon/icon_1024.png"
ICON_ARGS=("$ICON_PNG")
if [[ -d "$ROOT_DIR/android/app/src/main/res" ]]; then
    ICON_ARGS+=(--android-res "$ROOT_DIR/android/app/src/main/res")
fi
if ! swift scripts/make_icon.swift "${ICON_ARGS[@]}" 2>/dev/null; then
    swiftc -O scripts/make_icon.swift -o build/make_icon
    ./build/make_icon "${ICON_ARGS[@]}"
fi

ICONSET="build/icon/AppIcon.iconset"
sips -z 16 16     "$ICON_PNG" --out "$ICONSET/icon_16x16.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET/icon_32x32.png" >/dev/null
sips -z 64 64     "$ICON_PNG" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "$ICON_PNG" --out "$ICONSET/icon_128x128.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET/icon_256x256.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET/icon_512x512.png" >/dev/null
cp "$ICON_PNG" "$ICONSET/icon_512x512@2x.png"

iconutil -c icns "$ICONSET" -o dist/MacPDF.app/Contents/Resources/AppIcon.icns

echo "==> Ad-hoc signing MacPDF.app..."
xattr -cr dist/MacPDF.app
codesign --force --deep --sign - dist/MacPDF.app
codesign -v dist/MacPDF.app

echo "==> Creating MacPDF.dmg..."
STAGING="build/dmg_staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
ditto dist/MacPDF.app "$STAGING/MacPDF.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "MacPDF" -srcfolder "$STAGING" -ov -format UDZO dist/MacPDF.dmg >/dev/null
rm -rf "$STAGING"

echo "==> Build complete:"
echo "    App: $ROOT_DIR/dist/MacPDF.app"
echo "    DMG: $ROOT_DIR/dist/MacPDF.dmg"
