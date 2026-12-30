#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/RimeStudio.app"

cd "$PROJECT_DIR"

if [ "${SKIP_TESTS:-0}" != "1" ] && [ -d "$PROJECT_DIR/Tests" ]; then
    echo "==> Running RimeStudio unit tests..."
    swift test --disable-sandbox
fi

echo "==> Building RimeStudio size-optimized release binary (arm64)..."
swift build -c release --disable-sandbox --arch arm64 \
    -Xswiftc -Osize \
    -Xlinker -dead_strip

BIN_PATH="$PROJECT_DIR/.build/arm64-apple-macosx/release/RimeStudio"
if [ ! -f "$BIN_PATH" ]; then
    BIN_PATH="$PROJECT_DIR/.build/release/RimeStudio"
fi
if [ ! -f "$BIN_PATH" ]; then
    echo "ERROR: Built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling RimeStudio.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/RimeStudio"
chmod +x "$APP_DIR/Contents/MacOS/RimeStudio"

echo "==> Stripping local symbols..."
strip -u -r "$APP_DIR/Contents/MacOS/RimeStudio" 2>/dev/null || strip "$APP_DIR/Contents/MacOS/RimeStudio"

cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

echo "==> Generating macOS .icns app icon..."
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$APP_DIR/Contents/Resources/AppIcon.icns"

SIGN_ID="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | awk -F'"' '/MacTools Local Signer/{print $2; exit}' || true)"
fi
if [ -n "$SIGN_ID" ]; then
    echo "==> Signing RimeStudio.app with identity: $SIGN_ID..."
    codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
    echo "==> Ad-hoc signing RimeStudio.app..."
    codesign --force --deep --sign - --identifier com.rimestudio.app "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

echo "==> Done! Bundle ready at: $APP_DIR"
du -sh "$APP_DIR"
