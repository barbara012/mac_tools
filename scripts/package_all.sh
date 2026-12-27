#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Unified manifest-driven build, validation & DMG packaging script.
# Used both locally and in GitHub Actions.
#
# Usage:
#   bash scripts/package_all.sh                 # Validate, build & package all apps
#   bash scripts/package_all.sh --check         # Fast static & manifest checks only
#   bash scripts/package_all.sh lunacal         # Build & package only selected app(s)
# ==============================================================================

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/apps.manifest"
OUT_DIR="${OUT_DIR:-$ROOT/release-dist}"
REPO_SLUG="barbara012/mac_tools"

CHECK_ONLY=0
FILTER_IDS=()

while [ $# -gt 0 ]; do
    case "$1" in
        --check) CHECK_ONLY=1; shift ;;
        -h|--help)
            echo "Usage: bash scripts/package_all.sh [--check] [app-id ...]"
            exit 0
            ;;
        *)
            FILTER_IDS+=("$1")
            shift
            ;;
    esac
done

if [ ! -f "$MANIFEST" ]; then
    echo "❌ Missing manifest file: $MANIFEST" >&2
    exit 1
fi

APP_IDS=()
APP_BUNDLES=()
APP_DMGS=()
APP_VOLS=()
APP_PROCS=()
APP_MIN_OS=()
APP_BUILD_SCRIPTS=()
APP_BUILD_DEPS=()
APP_ALIASES=()
APP_SUMMARIES=()

load_and_validate_manifest() {
    local line_no=0
    while IFS= read -r raw_line || [ -n "$raw_line" ]; do
        line_no=$((line_no + 1))
        local line="${raw_line%$'\r'}"
        case "$line" in
            ""|\#*) continue ;;
        esac

        local id app_bundle dmg_name vol_name process_name min_macos build_script build_deps aliases summary extra
        IFS='|' read -r id app_bundle dmg_name vol_name process_name min_macos build_script build_deps aliases summary extra <<EOF
$line
EOF
        if [ -n "${extra:-}" ] || [ -z "$id" ] || [ -z "$app_bundle" ] || [ -z "$dmg_name" ] || [ -z "$vol_name" ] || [ -z "$process_name" ] || [ -z "$min_macos" ] || [ -z "$build_script" ] || [ -z "$build_deps" ] || [ -z "$aliases" ] || [ -z "$summary" ]; then
            echo "❌ Invalid apps.manifest format at line $line_no (expected 10 pipe-separated fields): $line" >&2
            exit 1
        fi

        # Validate unique ID
        if [ ${#APP_IDS[@]} -gt 0 ]; then
            local existing
            for existing in "${APP_IDS[@]}"; do
                if [ "$existing" = "$id" ]; then
                    echo "❌ Duplicate app id '$id' at line $line_no" >&2
                    exit 1
                fi
            done
        fi

        # Validate ASCII-only dmg_name
        case "$dmg_name" in
            *[!a-zA-Z0-9._-]*|*.dmg)
                if [ "${dmg_name%.dmg}" = "$dmg_name" ]; then
                    echo "❌ dmg_name must end with .dmg at line $line_no: $dmg_name" >&2
                    exit 1
                fi
                ;;
        esac
        if printf '%s' "$dmg_name" | LC_ALL=C grep -q '[^a-zA-Z0-9._-]'; then
            echo "❌ dmg_name must be ASCII-only ([a-zA-Z0-9._-]) at line $line_no: $dmg_name" >&2
            exit 1
        fi

        # Validate integer min_macos
        case "$min_macos" in
            *[!0-9]*)
                echo "❌ min_macos must be an integer at line $line_no: $min_macos" >&2
                exit 1
                ;;
        esac

        if [ ! -d "$ROOT/apps/$id" ]; then
            echo "❌ Missing app directory: apps/$id (line $line_no)" >&2
            exit 1
        fi
        if [ ! -f "$ROOT/$build_script" ]; then
            echo "❌ Missing build script: $build_script (line $line_no)" >&2
            exit 1
        fi

        APP_IDS+=("$id")
        APP_BUNDLES+=("$app_bundle")
        APP_DMGS+=("$dmg_name")
        APP_VOLS+=("$vol_name")
        APP_PROCS+=("$process_name")
        APP_MIN_OS+=("$min_macos")
        APP_BUILD_SCRIPTS+=("$build_script")
        APP_BUILD_DEPS+=("$build_deps")
        APP_ALIASES+=("$aliases")
        APP_SUMMARIES+=("$summary")
    done < "$MANIFEST"

    if [ ${#APP_IDS[@]} -eq 0 ]; then
        echo "❌ apps.manifest contains no app entries." >&2
        exit 1
    fi
}

run_static_checks() {
    echo "==> Validating manifest & shell scripts (${#APP_IDS[@]} apps)..."
    bash -n "$ROOT/install.sh"
    bash -n "$ROOT/scripts/package_all.sh"

    local i=0
    while [ "$i" -lt "${#APP_IDS[@]}" ]; do
        bash -n "$ROOT/${APP_BUILD_SCRIPTS[$i]}"
        i=$((i + 1))
    done

    # Guard against hardcoded personal home paths (e.g. /Users/<username>/...)
    local home_pat='/''Users/[A-Za-z0-9._-]+/'
    if grep -rnE "$home_pat" "$ROOT/apps.manifest" "$ROOT/install.sh" "$ROOT/scripts" "$ROOT/apps" \
        --exclude-dir=.build --exclude-dir=build --exclude-dir=dist >/dev/null 2>&1; then
        echo "❌ Hardcoded personal home path detected:" >&2
        grep -rnE "$home_pat" "$ROOT/apps.manifest" "$ROOT/install.sh" "$ROOT/scripts" "$ROOT/apps" \
            --exclude-dir=.build --exclude-dir=build --exclude-dir=dist >&2
        exit 1
    fi
    echo "✅ Static checks passed."
}

load_and_validate_manifest
run_static_checks

if [ "$CHECK_ONLY" -eq 1 ]; then
    exit 0
fi

# Determine which indices to build/package
SELECTED_INDICES=()
PACKAGING_ALL=1
if [ ${#FILTER_IDS[@]} -eq 0 ]; then
    i=0
    while [ "$i" -lt "${#APP_IDS[@]}" ]; do
        SELECTED_INDICES+=("$i")
        i=$((i + 1))
    done
else
    PACKAGING_ALL=0
    for want in "${FILTER_IDS[@]}"; do
        found=-1
        i=0
        while [ "$i" -lt "${#APP_IDS[@]}" ]; do
            if [ "${APP_IDS[$i]}" = "$want" ]; then
                found="$i"
                break
            fi
            i=$((i + 1))
        done
        if [ "$found" -lt 0 ]; then
            echo "❌ Unknown app id in apps.manifest: $want" >&2
            exit 1
        fi
        SELECTED_INDICES+=("$found")
    done
fi

mkdir -p "$OUT_DIR"

# 1. Build & verify codesign for each selected app
total="${#SELECTED_INDICES[@]}"
step=0
for idx in "${SELECTED_INDICES[@]}"; do
    step=$((step + 1))
    id="${APP_IDS[$idx]}"
    bundle="${APP_BUNDLES[$idx]}"
    build_script="${APP_BUILD_SCRIPTS[$idx]}"
    built_app="$ROOT/apps/$id/dist/$bundle"

    if [ "${SKIP_BUILD:-0}" != "1" ]; then
        echo "=== [$step/$total] Building $id ($bundle) ==="
        bash "$ROOT/$build_script"
    fi

    if [ ! -d "$built_app" ]; then
        echo "❌ Expected built app bundle not found: $built_app" >&2
        exit 1
    fi
    codesign --verify --deep --strict "$built_app"
done

# 2. Generate dynamic first-launch guide covering all selected apps
XATTR_PATHS=""
for idx in "${SELECTED_INDICES[@]}"; do
    b="${APP_BUNDLES[$idx]}"
    case "$b" in
        *" "*) XATTR_PATHS="${XATTR_PATHS} \"/Applications/${b}\"" ;;
        *)     XATTR_PATHS="${XATTR_PATHS} /Applications/${b}" ;;
    esac
done

GUIDE="$OUT_DIR/安装与首次打开说明.txt"
cat > "$GUIDE" <<EOF
==================================================
  mac_tools — 安装与首次打开说明 (Apple Silicon)
==================================================

1. 双击 .dmg 后，将应用拖入右侧「Applications（应用程序）」文件夹。
2. 由于应用采用本地 Ad-hoc 自签名（未经苹果公证），首次打开若提示
   「已损坏」或「无法验证开发者」，请打开「终端」执行：

   xattr -cr${XATTR_PATHS}

   或在「系统设置 → 隐私与安全性」最下方点击「仍要打开」。

也可以使用一行命令自动安装（自动解除隔离属性）：
   curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/main/install.sh | bash

查看全部可用工具：
   curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/main/install.sh | bash -s -- --list

项目主页：https://github.com/${REPO_SLUG}
EOF

# 3. Create individual DMGs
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
    local attempt=1
    while [ "$attempt" -le 3 ]; do
        if hdiutil create -volname "$vol_name" -srcfolder "$stage" -ov -format UDZO -imagekey zlib-level=9 "$out_dmg"; then
            break
        fi
        if [ "$attempt" -eq 3 ]; then
            echo "❌ hdiutil create failed after 3 attempts: $(basename "$out_dmg")" >&2
            rm -rf "$stage"
            exit 1
        fi
        echo "⚠️  hdiutil create transient failure (attempt $attempt/3), retrying in 3s..."
        sleep 3
        attempt=$((attempt + 1))
    done
    rm -rf "$stage"
}

DMG_FILES=()
for idx in "${SELECTED_INDICES[@]}"; do
    id="${APP_IDS[$idx]}"
    bundle="${APP_BUNDLES[$idx]}"
    dmg="${APP_DMGS[$idx]}"
    vol="${APP_VOLS[$idx]}"
    make_dmg "$ROOT/apps/$id/dist/$bundle" "$bundle" "$vol" "$OUT_DIR/$dmg"
    DMG_FILES+=("$dmg")
done

# 4. Create combined zip, checksums, versions.json & dynamic GitHub Release notes
(
    cd "$OUT_DIR"
    rm -f SHA256SUMS.txt
    if [ "$PACKAGING_ALL" -eq 1 ]; then
        echo "==> Creating combined zip archive (MacTools-arm64.zip)..."
        rm -f MacTools-arm64.zip
        zip -0 MacTools-arm64.zip "${DMG_FILES[@]}" "安装与首次打开说明.txt"
        shasum -a 256 "${DMG_FILES[@]}" MacTools-arm64.zip > SHA256SUMS.txt
    else
        shasum -a 256 "${DMG_FILES[@]}" > SHA256SUMS.txt
    fi
)

echo "==> Generating versions.json for in-app update checks..."
EFFECTIVE_TAG="${RELEASE_TAG:-}"
if [ -z "$EFFECTIVE_TAG" ]; then
    EFFECTIVE_TAG="$(git -C "$ROOT" describe --tags --exact-match 2>/dev/null || true)"
fi
VERSIONS_META_TSV="$OUT_DIR/_versions_meta.tsv"
: > "$VERSIONS_META_TSV"
for idx in "${SELECTED_INDICES[@]}"; do
    id="${APP_IDS[$idx]}"
    bundle="${APP_BUNDLES[$idx]}"
    dmg="${APP_DMGS[$idx]}"
    min_os="${APP_MIN_OS[$idx]}"
    plist="$ROOT/apps/$id/dist/$bundle/Contents/Info.plist"
    short_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || echo "0.0.0")"
    build_num="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null || echo "0")"
    dmg_sha="$(shasum -a 256 "$OUT_DIR/$dmg" | awk '{print $1}')"
    dmg_size="$(stat -f%z "$OUT_DIR/$dmg" 2>/dev/null || wc -c < "$OUT_DIR/$dmg" | tr -d ' ')"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$id" "$bundle" "$short_ver" "$build_num" "$min_os" "$dmg" "$dmg_sha" "$dmg_size" >> "$VERSIONS_META_TSV"
done

python3 - "$VERSIONS_META_TSV" "$OUT_DIR/versions.json" "$REPO_SLUG" "$EFFECTIVE_TAG" << 'PYEOF'
import datetime, json, sys

tsv_path, out_path, repo_slug, tag = sys.argv[1:5]
apps = {}
with open(tsv_path, "r", encoding="utf-8") as f:
    for raw in f:
        line = raw.rstrip("\n")
        if not line:
            continue
        app_id, bundle, ver, build_str, min_os, dmg, sha, size_str = line.split("\t")
        try:
            build_int = int(build_str)
        except ValueError:
            build_int = 0
        if tag:
            dl_url = f"https://github.com/{repo_slug}/releases/download/{tag}/{dmg}"
        else:
            dl_url = f"https://github.com/{repo_slug}/releases/latest/download/{dmg}"
        apps[app_id] = {
            "app_bundle": bundle,
            "version": ver,
            "build": build_int,
            "min_macos": int(min_os),
            "dmg": dmg,
            "download_url": dl_url,
            "sha256": sha,
            "size_bytes": int(size_str),
        }

payload = {
    "schema_version": 1,
    "generated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "release_tag": tag if tag else "latest",
    "release_url": f"https://github.com/{repo_slug}/releases/tag/{tag}" if tag else f"https://github.com/{repo_slug}/releases/latest",
    "apps": apps,
}
with open(out_path, "w", encoding="utf-8") as out:
    json.dump(payload, out, indent=2, ensure_ascii=False)
    out.write("\n")
PYEOF
rm -f "$VERSIONS_META_TSV"

NOTES="$OUT_DIR/RELEASE_NOTES.md"
{
    cat <<EOF
## 🚀 一键安装（终端或 AI Agent）

\`\`\`bash
# 查看当前工具箱全部应用及安装状态
curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/main/install.sh | bash -s -- --list

# 安装 / 更新全部工具（自动下载安装包、放入 /Applications 并解除隔离）
curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/main/install.sh | bash

# 或单独安装某一款
EOF
    for idx in "${SELECTED_INDICES[@]}"; do
        echo "curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/main/install.sh | bash -s -- ${APP_IDS[$idx]}"
    done
    cat <<EOF
\`\`\`

## 📦 包含安装包（Apple Silicon / M 系列芯片）

EOF
    for idx in "${SELECTED_INDICES[@]}"; do
        echo "* **${APP_DMGS[$idx]}**（\`${APP_BUNDLES[$idx]}\`，macOS ${APP_MIN_OS[$idx]}.0+）：${APP_SUMMARIES[$idx]}"
    done
    if [ "$PACKAGING_ALL" -eq 1 ]; then
        echo "* **MacTools-arm64.zip**：全部工具打包合集"
    fi
    cat <<EOF

> 若手动下载 \`.dmg\` 后首次打开提示「已损坏」或「无法验证开发者」，请拖入 \`/Applications\` 后在终端运行：\`xattr -cr${XATTR_PATHS}\`
EOF
} > "$NOTES"

echo "✅ Packaging complete! Outputs in $OUT_DIR:"
ls -lh "$OUT_DIR"
cat "$OUT_DIR/SHA256SUMS.txt"
