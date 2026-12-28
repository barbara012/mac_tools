#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="冰美式"
APP_BUNDLE="$ROOT/dist/${APP_NAME}.app"
ICON_SRC="$ROOT/assets/coffee_badge.jpg"
GEOIP_SRC="$ROOT/assets/geoip.metadb"

echo "==> 1/5 Building ARM64 Go core & helper binaries..."
mkdir -p "$ROOT/build"
NEED_CORE=0
NEED_HELPER=0
if [ ! -x "$ROOT/build/iced-americano-core" ] || [ "$ROOT/core-go/cmd/core/main.go" -nt "$ROOT/build/iced-americano-core" ]; then
    NEED_CORE=1
fi
if [ ! -x "$ROOT/build/iced-americano-helper" ] || [ "$ROOT/core-go/cmd/helper/main.go" -nt "$ROOT/build/iced-americano-helper" ]; then
    NEED_HELPER=1
fi
if [ "$NEED_CORE" -eq 1 ] || [ "$NEED_HELPER" -eq 1 ]; then
    (
        cd "$ROOT/core-go"
        export GOCACHE="${GOCACHE:-/tmp/gocache}"
        if [ "$NEED_CORE" -eq 1 ]; then
            CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -tags with_gvisor -ldflags="-s -w" -o "$ROOT/build/iced-americano-core" ./cmd/core
        fi
        if [ "$NEED_HELPER" -eq 1 ]; then
            CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags="-s -w" -o "$ROOT/build/iced-americano-helper" ./cmd/helper
        fi
    )
fi

cd "$ROOT"
if [ "${SKIP_TESTS:-0}" != "1" ]; then
    echo "==> 2/5 Running Swift unit tests..."
    swift test --disable-sandbox
fi

echo "==> 3/5 Building optimized Swift 6 Release binary (arm64)..."
swift build --disable-sandbox -c release --arch arm64
SWIFT_BIN="$ROOT/.build/arm64-apple-macosx/release/IcedAmericano"
if [ ! -x "$SWIFT_BIN" ]; then
    SWIFT_BIN="$ROOT/.build/release/IcedAmericano"
fi

export TMPDIR="/tmp"
echo "==> 4/5 Generating macOS AppIcon.icns..."
if [ -f "$ICON_SRC" ]; then
    swift - "$ICON_SRC" "$ROOT/build/AppIcon.icns" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let srcPath = CommandLine.arguments[1]
let outIcnsPath = CommandLine.arguments[2]
guard let srcImg = NSImage(contentsOfFile: srcPath),
      let cgSrc = srcImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load source icon\n", stderr)
    exit(1)
}

func renderIconPNG(px: Int) -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: cs, bitmapInfo: info) else {
        exit(1)
    }
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: px, height: px))

    let f = CGFloat(px)
    let inset = f * 0.098
    let rect = CGRect(x: inset, y: inset, width: f - inset * 2, height: f - inset * 2)
    let radius = rect.width * 0.224
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -f * 0.012), blur: f * 0.032, color: CGColor(gray: 0, alpha: 0.28))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 0.98, green: 0.97, blue: 0.96, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.draw(cgSrc, in: rect)
    ctx.restoreGState()

    guard let outImg = ctx.makeImage() else { exit(1) }
    let rep = NSBitmapImageRep(cgImage: outImg)
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    return png
}

let chunks: [(String, Int)] = [
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
]

var pngCache: [Int: Data] = [:]
var body = Data()
for (ostype, px) in chunks {
    let png = pngCache[px] ?? {
        let rendered = renderIconPNG(px: px)
        pngCache[px] = rendered
        return rendered
    }()
    body.append(contentsOf: ostype.utf8)
    var len = UInt32(png.count + 8).bigEndian
    body.append(Data(bytes: &len, count: 4))
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(body.count + 8).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(body)
try! icns.write(to: URL(fileURLWithPath: outIcnsPath), options: .atomic)
SWIFT
fi

echo "==> 5/5 Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$SWIFT_BIN" "$APP_BUNDLE/Contents/MacOS/IcedAmericano"
strip -u -r "$APP_BUNDLE/Contents/MacOS/IcedAmericano" 2>/dev/null || strip "$APP_BUNDLE/Contents/MacOS/IcedAmericano"
cp "$ROOT/build/iced-americano-core" "$APP_BUNDLE/Contents/MacOS/iced-americano-core"
cp "$ROOT/build/iced-americano-helper" "$APP_BUNDLE/Contents/MacOS/iced-americano-helper"
chmod +x "$APP_BUNDLE/Contents/MacOS/"*

if [ -f "$ROOT/build/AppIcon.icns" ]; then
    cp "$ROOT/build/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
if [ -f "$ICON_SRC" ]; then
    cp "$ICON_SRC" "$APP_BUNDLE/Contents/Resources/coffee_badge.jpg"
fi
if [ -f "$GEOIP_SRC" ]; then
    cp "$GEOIP_SRC" "$APP_BUNDLE/Contents/Resources/geoip.metadb"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>冰美式</string>
    <key>CFBundleDisplayName</key>
    <string>冰美式</string>
    <key>CFBundleIdentifier</key>
    <string>com.icedamericano.mac</string>
    <key>CFBundleVersion</key>
    <string>10</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.6</string>
    <key>CFBundleExecutable</key>
    <string>IcedAmericano</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Proxy Configuration</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>conf</string>
                <string>yaml</string>
                <string>yml</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

SIGN_ID="${CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | awk -F'"' '/MacTools Local Signer/{print $2; exit}' || true)"
fi
if [ -n "$SIGN_ID" ]; then
    echo "==> Signing ${APP_NAME}.app with identity: $SIGN_ID..."
    codesign --force --deep --sign "$SIGN_ID" "$APP_BUNDLE"
else
    echo "==> Ad-hoc signing ${APP_NAME}.app..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"
echo "✅ Built successfully: $APP_BUNDLE"
du -sh "$APP_BUNDLE"
