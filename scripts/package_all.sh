#!/usr/bin/env bash
set -euo pipefail

# Unified build & DMG packaging script used both locally and in GitHub Actions.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT/release-dist}"

mkdir -p "$OUT_DIR"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
    echo "=== [1/3] Building LunaCal ==="
    bash "$ROOT/apps/lunacal/scripts/bundle_app.sh"

    echo "=== [2/3] Building CleanLens ==="
    bash "$ROOT/apps/cleanlens/scripts/bundle_app.sh"

    echo "=== [3/3] Building 冰美式 (IcedAmericano) ==="
    bash "$ROOT/apps/iced-americano/scripts/build_app.sh"
fi

GUIDE="$OUT_DIR/安装与首次打开说明.txt"
cat > "$GUIDE" <<'EOF'
==================================================
  mac_tools — 安装与首次打开说明 (Apple Silicon)
==================================================

1. 双击 .dmg 后，将应用拖入右侧「Applications（应用程序）」文件夹。
2. 由于应用采用本地 Ad-hoc 自签名（未经苹果公证），首次打开若提示
   「已损坏」或「无法验证开发者」，请打开「终端」执行：

   xattr -cr /Applications/LunaCal.app /Applications/CleanLens.app /Applications/冰美式.app

   或在「系统设置 → 隐私与安全性」最下方点击「仍要打开」。

也可以使用一行命令自动安装（自动解除隔离属性）：
   curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash

项目主页：https://github.com/barbara012/mac_tools
EOF

make_dmg() {
    local app_src="$1"
    local app_name="$2"
    local vol_name="$3"
    local out_dmg="$4"

    local stage="$OUT_DIR/_stage_${vol_name// /_}"
    rm -rf "$stage" "$out_dmg"
    mkdir -p "$stage"
    ditto "$app_src" "$stage/$app_name"
    ln -s /Applications "$stage/Applications"
    cp "$GUIDE" "$stage/安装与首次打开说明.txt"

    echo "==> Creating DMG: $(basename "$out_dmg")"
    hdiutil create -volname "$vol_name" -srcfolder "$stage" -ov -format UDZO -imagekey zlib-level=9 "$out_dmg"
    rm -rf "$stage"
}

make_dmg "$ROOT/apps/lunacal/dist/LunaCal.app"        "LunaCal.app"   "LunaCal"       "$OUT_DIR/LunaCal-arm64.dmg"
make_dmg "$ROOT/apps/cleanlens/dist/CleanLens.app"    "CleanLens.app" "CleanLens"     "$OUT_DIR/CleanLens-arm64.dmg"
make_dmg "$ROOT/apps/iced-americano/dist/冰美式.app"  "冰美式.app"    "IcedAmericano" "$OUT_DIR/IcedAmericano-arm64.dmg"

echo "==> Creating combined zip archive..."
(
    cd "$OUT_DIR"
    rm -f MacTools-arm64.zip SHA256SUMS.txt
    zip -0 MacTools-arm64.zip LunaCal-arm64.dmg CleanLens-arm64.dmg IcedAmericano-arm64.dmg 安装与首次打开说明.txt
    shasum -a 256 LunaCal-arm64.dmg CleanLens-arm64.dmg IcedAmericano-arm64.dmg MacTools-arm64.zip > SHA256SUMS.txt
)

echo "✅ Packaging complete! Outputs in $OUT_DIR:"
ls -lh "$OUT_DIR"
cat "$OUT_DIR/SHA256SUMS.txt"
