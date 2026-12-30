#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/ChatDeck.app"

cd "$PROJECT_DIR"

if [ "${SKIP_TESTS:-0}" != "1" ] && [ -d "$PROJECT_DIR/Tests" ]; then
    echo "==> Running ChatDeck unit tests..."
    swift test --disable-sandbox
fi

echo "==> Building ChatDeck size-optimized release binary (arm64)..."
swift build -c release --disable-sandbox --arch arm64 \
    -Xswiftc -Osize \
    -Xlinker -dead_strip

BIN_PATH="$PROJECT_DIR/.build/arm64-apple-macosx/release/ChatDeck"
if [ ! -f "$BIN_PATH" ]; then
    BIN_PATH="$PROJECT_DIR/.build/release/ChatDeck"
fi
if [ ! -f "$BIN_PATH" ]; then
    echo "ERROR: Built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling ChatDeck.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/ChatDeck"
chmod +x "$APP_DIR/Contents/MacOS/ChatDeck"

echo "==> Stripping local symbols..."
strip -u -r "$APP_DIR/Contents/MacOS/ChatDeck" 2>/dev/null || strip "$APP_DIR/Contents/MacOS/ChatDeck"

# SwiftPM stamps LC_BUILD_VERSION sdk = minos (14.0), which forces macOS 26/27 into legacy
# Sonoma compatibility mode and disables native Liquid Glass & system transparency settings.
# Stamp the actual host Xcode SDK version while keeping minos = 14.0 for full backward compatibility.
SDK_VER="$(xcrun --show-sdk-version 2>/dev/null || true)"
if [ -n "$SDK_VER" ] && command -v vtool >/dev/null 2>&1; then
    echo "==> Stamping LC_BUILD_VERSION (minos 14.0, sdk $SDK_VER) for native Liquid Glass..."
    vtool -set-build-version macos 14.0 "$SDK_VER" -replace \
        -output "$APP_DIR/Contents/MacOS/ChatDeck" \
        "$APP_DIR/Contents/MacOS/ChatDeck"
fi

cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

echo "==> Generating macOS .icns app icon..."
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$APP_DIR/Contents/Resources/AppIcon.icns"

SIGN_ID="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | awk -F'"' '/MacTools Local Signer/{print $2; exit}' || true)"
fi
if [ -n "$SIGN_ID" ]; then
    echo "==> Signing ChatDeck.app with identity: $SIGN_ID..."
    codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
    echo "==> Ad-hoc signing ChatDeck.app..."
    codesign --force --deep --sign - --identifier com.chatdeck.app "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

echo "==> Done! Bundle ready at: $APP_DIR"
du -sh "$APP_DIR"
