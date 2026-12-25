#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
source ./release-version.sh
nook_read_version
RELEASE_DIR="${NOOK_RELEASE_DIR:-$PWD/dist}"
STAGING="$(mktemp -d -t nook-app)"
trap 'rm -rf "$STAGING"' EXIT
if [[ "${1:-}" == "--universal" ]]; then
    swift build -c release --arch arm64
    swift build -c release --arch x86_64
else
    swift build -c release
fi
APP="$STAGING/Nook.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [[ "${1:-}" == "--universal" ]]; then
    lipo -create .build/arm64-apple-macosx/release/ProjectShelf .build/x86_64-apple-macosx/release/ProjectShelf -output "$APP/Contents/MacOS/ProjectShelf"
else
    cp .build/release/ProjectShelf "$APP/Contents/MacOS/ProjectShelf"
fi
if [[ "${1:-}" == "--universal" ]]; then
    strip -S "$APP/Contents/MacOS/ProjectShelf"
fi
ICONSET="$STAGING/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/suiqu-icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/suiqu-icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.1//EN" "http://www.apple.com/DTDs/PropertyList-1.1.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Nook</string>
<key>CFBundleDisplayName</key><string>Nook</string>
<key>CFBundleIdentifier</key><string>local.projectshelf.app</string>
<key>CFBundleExecutable</key><string>ProjectShelf</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$NOOK_VERSION</string>
<key>CFBundleVersion</key><string>$NOOK_BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHumanReadableCopyright</key><string>本地项目素材管理</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
plutil -lint "$APP/Contents/Info.plist"
mkdir -p "$RELEASE_DIR"
FINAL="$RELEASE_DIR/Nook.app"
if [[ -e "$FINAL" ]] || [[ -L "$FINAL" ]]; then
    BACKUP="$(mktemp -d "$RELEASE_DIR/.nook-backup.XXXXXXXX")"
    mv "$FINAL" "$BACKUP/Nook.app"
    if ! mv "$APP" "$FINAL"; then
        mv "$BACKUP/Nook.app" "$FINAL"
        rmdir "$BACKUP"
        exit 1
    fi
    print -u2 "Previous app preserved at $BACKUP/Nook.app"
else
    mv "$APP" "$FINAL"
fi
print "$FINAL"
