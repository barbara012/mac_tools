#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/CatCursor.app"

cd "$PROJECT_DIR"

if [ "${SKIP_TESTS:-0}" != "1" ]; then
    echo "==> Running CatCursor unit tests..."
    swift test --disable-sandbox
fi

echo "==> Building CatCursor size-optimized release binary (arm64)..."
swift build -c release --disable-sandbox --arch arm64 \
    -Xswiftc -Osize \
    -Xlinker -dead_strip

BIN_PATH="$PROJECT_DIR/.build/arm64-apple-macosx/release/CatCursor"
if [ ! -f "$BIN_PATH" ]; then
    BIN_PATH="$PROJECT_DIR/.build/release/CatCursor"
fi
if [ ! -f "$BIN_PATH" ]; then
    echo "ERROR: Built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling CatCursor.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/Sounds"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/CatCursor"
chmod +x "$APP_DIR/Contents/MacOS/CatCursor"

echo "==> Stripping local symbols..."
strip -u -r "$APP_DIR/Contents/MacOS/CatCursor" 2>/dev/null || strip "$APP_DIR/Contents/MacOS/CatCursor"

cp "$PROJECT_DIR/Sources/CatCursor/Resources/animals.js" "$APP_DIR/Contents/Resources/animals.js"
cp "$PROJECT_DIR/Sources/CatCursor/Resources/yarn.js" "$APP_DIR/Contents/Resources/yarn.js"
cp "$PROJECT_DIR/Sources/CatCursor/Resources/Geometry.js" "$APP_DIR/Contents/Resources/Geometry.js"
cp "$PROJECT_DIR/Sources/CatCursor/Resources/Sounds/"*.mp3 "$APP_DIR/Contents/Resources/Sounds/"
cp "$PROJECT_DIR/LICENSE" "$APP_DIR/Contents/Resources/LICENSE"

echo "==> Generating macOS .icns app icon..."
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>CatCursor</string>
    <key>CFBundleExecutable</key>
    <string>CatCursor</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.catcursor.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>CatCursor</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.4.2</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

SIGN_ID="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | awk -F'"' '/MacTools Local Signer/{print $2; exit}' || true)"
fi
if [ -n "$SIGN_ID" ]; then
    echo "==> Signing CatCursor.app with identity: $SIGN_ID..."
    codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
    echo "==> Ad-hoc signing CatCursor.app..."
    codesign --force --deep --sign - "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

echo "==> Done! Bundle ready at: $APP_DIR"
du -sh "$APP_DIR"
