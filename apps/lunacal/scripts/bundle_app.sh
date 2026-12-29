#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/LunaCal.app"

cd "$PROJECT_DIR"

if [ "${SKIP_TESTS:-0}" != "1" ]; then
    echo "==> Running LunaCal unit tests..."
    swift test --disable-sandbox
fi

echo "==> Building LunaCal size-optimized release binary (arm64)..."
swift build -c release --disable-sandbox --arch arm64 \
    -Xswiftc -Osize \
    -Xlinker -dead_strip

BIN_PATH="$PROJECT_DIR/.build/arm64-apple-macosx/release/LunaCal"
if [ ! -f "$BIN_PATH" ]; then
    BIN_PATH="$PROJECT_DIR/.build/release/LunaCal"
fi
if [ ! -f "$BIN_PATH" ]; then
    echo "ERROR: Built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling LunaCal.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/LunaCal"
chmod +x "$APP_DIR/Contents/MacOS/LunaCal"

echo "==> Stripping local symbols..."
strip -u -r "$APP_DIR/Contents/MacOS/LunaCal" 2>/dev/null || strip "$APP_DIR/Contents/MacOS/LunaCal"

cp "$PROJECT_DIR/Sources/LunaCal/Resources/china_holidays.json" "$APP_DIR/Contents/Resources/china_holidays.json"

echo "==> Generating macOS .icns app icon..."
swift "$PROJECT_DIR/scripts/generate_icon.swift" \
    "$PROJECT_DIR/assets/app_icon.jpg" \
    "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>LunaCal</string>
    <key>CFBundleExecutable</key>
    <string>LunaCal</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.lunacal.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LunaCal</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.3</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSCalendarsUsageDescription</key>
    <string>需要访问您的日历以在 LunaCal 中异步展示和管理日程事件。数据仅在本地处理，不会上传。</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>需要访问您的日历以在 LunaCal 中异步展示、创建和编辑日程事件。数据仅在本地处理，不会上传。</string>
    <key>NSRemindersUsageDescription</key>
    <string>需要访问您的提醒事项以在 LunaCal 中异步展示和管理待办任务。数据仅在本地处理，不会上传。</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>需要访问您的提醒事项以在 LunaCal 中异步展示、勾选和编辑待办任务。数据仅在本地处理，不会上传。</string>
</dict>
</plist>
EOF

SIGN_ID="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | awk -F'"' '/MacTools Local Signer/{print $2; exit}' || true)"
fi
if [ -n "$SIGN_ID" ]; then
    echo "==> Signing LunaCal.app with identity: $SIGN_ID..."
    codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
    echo "==> Ad-hoc signing LunaCal.app..."
    codesign --force --deep --sign - "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

echo "==> Done! Bundle ready at: $APP_DIR"
du -sh "$APP_DIR"
