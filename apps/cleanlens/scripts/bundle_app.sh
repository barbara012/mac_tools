#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/CleanLens.app"

cd "$PROJECT_DIR"

if [ "${SKIP_TESTS:-0}" != "1" ]; then
    echo "==> Running CleanLens unit tests..."
    swift test --disable-sandbox
fi

echo "==> Building CleanLens size-optimized release binary (arm64)..."
swift build -c release --disable-sandbox --arch arm64 \
    -Xswiftc -Osize \
    -Xlinker -dead_strip

BIN_PATH="$PROJECT_DIR/.build/arm64-apple-macosx/release/CleanLens"
if [ ! -f "$BIN_PATH" ]; then
    BIN_PATH="$PROJECT_DIR/.build/release/CleanLens"
fi
if [ ! -f "$BIN_PATH" ]; then
    echo "ERROR: Built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling CleanLens.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/CleanLens"
chmod +x "$APP_DIR/Contents/MacOS/CleanLens"

echo "==> Stripping local symbols..."
strip -u -r "$APP_DIR/Contents/MacOS/CleanLens" 2>/dev/null || strip "$APP_DIR/Contents/MacOS/CleanLens"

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
    <string>CleanLens</string>
    <key>CFBundleExecutable</key>
    <string>CleanLens</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.cleanlens.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>CleanLens</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.5</string>
    <key>CFBundleVersion</key>
    <string>11</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing CleanLens.app..."
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "==> Done! Bundle ready at: $APP_DIR"
du -sh "$APP_DIR"
