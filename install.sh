#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# mac_tools — Manifest-driven one-line installer for Apple Silicon macOS tools
# Designed for both humans and AI coding agents (pure Bash 3.2, zero extra deps).
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- --list
#   bash install.sh [options] [all | <app-id> ...]
#
# Options:
#   --list            List all available apps in apps.manifest and local install status
#   --from-source     Force local source build instead of downloading GitHub Release DMGs
#   --version <tag>   Download a specific GitHub Release tag (default: latest)
#   --dir <path>      Target install directory (default: /Applications, fallback ~/Applications)
#   --open            Launch installed app(s) after installation
#   -h, --help        Show this help message
# ==============================================================================

REPO_SLUG="barbara012/mac_tools"
REPO_HTTPS="https://github.com/${REPO_SLUG}.git"
REPO_SSH="git@github.com:${REPO_SLUG}.git"

SHOW_LIST=0
FROM_SOURCE=0
RELEASE_TAG="latest"
INSTALL_DIR="/Applications"
AUTO_OPEN=0
RAW_TARGETS=()

usage() {
    cat <<'EOF'
Usage: install.sh [options] [all | <app-id-or-alias> ...]

Options:
  --list              List all available tools from apps.manifest and check local status
  --from-source       Build from source locally instead of downloading Release DMGs
  --version <tag>     Install a specific GitHub Release tag (e.g. v1.0.1; default: latest)
  --dir <path>        Install destination directory (default: /Applications)
  --open              Launch installed app(s) after install
  -h, --help          Show help

Examples:
  bash install.sh --list                # Show all available apps & install status
  bash install.sh                       # Install/update all apps
  bash install.sh lunacal cleanlens     # Install specific apps (supports Chinese aliases)
  bash install.sh --from-source lunacal # Build & install LunaCal from source
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --list|list)   SHOW_LIST=1; shift ;;
        --from-source) FROM_SOURCE=1; shift ;;
        --version)     RELEASE_TAG="${2:?Missing tag after --version}"; shift 2 ;;
        --dir)         INSTALL_DIR="${2:?Missing path after --dir}"; shift 2 ;;
        --open)        AUTO_OPEN=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        -*)
            echo "❌ Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
        *)
            RAW_TARGETS+=("$1")
            shift
            ;;
    esac
done

WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/mac_tools_install.XXXXXX")"
REPO_DIR=""
MANIFEST_FILE=""
cleanup() {
    rm -rf "$WORK_TMP"
}
trap cleanup EXIT

# Detect if script is already running inside a local mac_tools checkout
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [ -f "$SCRIPT_DIR/apps.manifest" ] && [ -d "$SCRIPT_DIR/apps" ]; then
        REPO_DIR="$SCRIPT_DIR"
        MANIFEST_FILE="$SCRIPT_DIR/apps.manifest"
    fi
fi

# ASCII-only lowercase helper (UTF-8 safe, Bash 3.2 compatible)
to_lower() {
    printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z'
}

ensure_repo_checkout() {
    if [ -n "$REPO_DIR" ] && [ -f "$REPO_DIR/apps.manifest" ] && [ -d "$REPO_DIR/apps" ]; then
        return 0
    fi
    REPO_DIR="$WORK_TMP/mac_tools"
    echo "==> Cloning ${REPO_SLUG}..."
    if git clone --depth 1 "$REPO_HTTPS" "$REPO_DIR" 2>/dev/null; then
        MANIFEST_FILE="$REPO_DIR/apps.manifest"
        return 0
    fi
    echo "    HTTPS clone failed (private repo?), trying SSH (${REPO_SSH})..."
    if git clone --depth 1 "$REPO_SSH" "$REPO_DIR"; then
        MANIFEST_FILE="$REPO_DIR/apps.manifest"
        return 0
    fi
    echo "❌ Failed to clone repository via HTTPS or SSH." >&2
    return 1
}

fetch_manifest() {
    if [ -n "$MANIFEST_FILE" ] && [ -f "$MANIFEST_FILE" ]; then
        return 0
    fi

    local dest="$WORK_TMP/apps.manifest"
    local ref="main"
    if [ "$RELEASE_TAG" != "latest" ]; then
        ref="$RELEASE_TAG"
    fi

    # 1. Try gh CLI if authenticated (works seamlessly for private repos too)
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
        if gh api -H "Accept: application/vnd.github.raw+json" "repos/${REPO_SLUG}/contents/apps.manifest?ref=${ref}" > "$dest" 2>/dev/null && [ -s "$dest" ]; then
            MANIFEST_FILE="$dest"
            return 0
        fi
        if [ "$ref" != "main" ]; then
            if gh api -H "Accept: application/vnd.github.raw+json" "repos/${REPO_SLUG}/contents/apps.manifest?ref=main" > "$dest" 2>/dev/null && [ -s "$dest" ]; then
                MANIFEST_FILE="$dest"
                return 0
            fi
        fi
    fi

    # 2. Try raw GitHub URL (public repos, zero API rate limit)
    if curl -fsSL --connect-timeout 15 --max-time 30 "https://raw.githubusercontent.com/${REPO_SLUG}/${ref}/apps.manifest" -o "$dest" 2>/dev/null && [ -s "$dest" ]; then
        MANIFEST_FILE="$dest"
        return 0
    fi
    if [ "$ref" != "main" ]; then
        if curl -fsSL --connect-timeout 15 --max-time 30 "https://raw.githubusercontent.com/${REPO_SLUG}/main/apps.manifest" -o "$dest" 2>/dev/null && [ -s "$dest" ]; then
            MANIFEST_FILE="$dest"
            return 0
        fi
    fi

    # 3. Fallback: clone repo (handles private repo via SSH)
    ensure_repo_checkout
}

# Parallel arrays for Bash 3.2 compatibility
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

load_manifest() {
    fetch_manifest
    while IFS='|' read -r id app_bundle dmg_name vol_name process_name min_macos build_script build_deps aliases summary || [ -n "${id:-}" ]; do
        id="${id%$'\r'}"
        case "$id" in
            ""|\#*) continue ;;
        esac
        summary="${summary%$'\r'}"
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
    done < "$MANIFEST_FILE"

    if [ ${#APP_IDS[@]} -eq 0 ]; then
        echo "❌ No apps found in $MANIFEST_FILE" >&2
        exit 1
    fi
}

detect_installed_status() {
    local bundle="$1"
    local found_path=""
    if [ -d "$INSTALL_DIR/$bundle" ]; then
        found_path="$INSTALL_DIR/$bundle"
    elif [ -d "/Applications/$bundle" ]; then
        found_path="/Applications/$bundle"
    elif [ -d "$HOME/Applications/$bundle" ]; then
        found_path="$HOME/Applications/$bundle"
    fi

    if [ -z "$found_path" ]; then
        printf '未安装'
        return
    fi

    local ver=""
    if [ -x /usr/libexec/PlistBuddy ] && [ -f "$found_path/Contents/Info.plist" ]; then
        ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$found_path/Contents/Info.plist" 2>/dev/null || true)"
    fi
    if [ -n "$ver" ]; then
        printf '已安装 v%s' "$ver"
    else
        printf '已安装'
    fi
}

print_app_list() {
    echo "mac_tools 可用工具列表 (${#APP_IDS[@]} 款 | Apple Silicon arm64)："
    echo ""
    local i=0
    while [ "$i" -lt "${#APP_IDS[@]}" ]; do
        local st
        st="$(detect_installed_status "${APP_BUNDLES[$i]}")"
        printf '  %-16s  %-16s  macOS %s+  [%s]\n' \
            "${APP_IDS[$i]}" "${APP_BUNDLES[$i]}" "${APP_MIN_OS[$i]}" "$st"
        printf '    %s\n' "${APP_SUMMARIES[$i]}"
        i=$((i + 1))
    done
    echo ""
    echo "安装示例："
    echo "  安装全部：curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/main/install.sh | bash"
    echo "  按需安装：curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/main/install.sh | bash -s -- ${APP_IDS[0]}"
}

resolve_app_index() {
    local query_lower
    query_lower="$(to_lower "$1")"
    local i=0
    while [ "$i" -lt "${#APP_IDS[@]}" ]; do
        local id_l bundle_l bundle_noext_l vol_l proc_l
        id_l="$(to_lower "${APP_IDS[$i]}")"
        bundle_l="$(to_lower "${APP_BUNDLES[$i]}")"
        bundle_noext_l="$(to_lower "${APP_BUNDLES[$i]%.app}")"
        vol_l="$(to_lower "${APP_VOLS[$i]}")"
        proc_l="$(to_lower "${APP_PROCS[$i]}")"

        if [ "$query_lower" = "$id_l" ] || [ "$query_lower" = "$bundle_l" ] || [ "$query_lower" = "$bundle_noext_l" ] || [ "$query_lower" = "$vol_l" ] || [ "$query_lower" = "$proc_l" ]; then
            echo "$i"
            return 0
        fi

        # Match comma-separated aliases
        local old_ifs="$IFS"
        IFS=','
        local alias_item
        for alias_item in ${APP_ALIASES[$i]}; do
            if [ "$query_lower" = "$(to_lower "$alias_item")" ]; then
                IFS="$old_ifs"
                echo "$i"
                return 0
            fi
        done
        IFS="$old_ifs"

        i=$((i + 1))
    done
    return 1
}

load_manifest

if [ "$SHOW_LIST" -eq 1 ]; then
    print_app_list
    exit 0
fi

# Environment checks
if [ "$(uname -s)" != "Darwin" ]; then
    echo "❌ mac_tools only supports macOS." >&2
    exit 1
fi

ARCH="$(uname -m)"
if [ "$ARCH" != "arm64" ]; then
    echo "❌ Currently only Apple Silicon (arm64 / M-series) Macs are supported (detected: $ARCH)." >&2
    exit 1
fi

MACOS_VER="$(sw_vers -productVersion)"
MACOS_MAJOR="${MACOS_VER%%.*}"

# Resolve requested targets against manifest
SELECTED_INDICES=()
if [ ${#RAW_TARGETS[@]} -eq 0 ]; then
    i=0
    while [ "$i" -lt "${#APP_IDS[@]}" ]; do
        SELECTED_INDICES+=("$i")
        i=$((i + 1))
    done
else
    for raw in "${RAW_TARGETS[@]}"; do
        raw_lower="$(to_lower "$raw")"
        if [ "$raw_lower" = "all" ]; then
            i=0
            while [ "$i" -lt "${#APP_IDS[@]}" ]; do
                SELECTED_INDICES+=("$i")
                i=$((i + 1))
            done
        else
            idx="$(resolve_app_index "$raw" || true)"
            if [ -z "$idx" ]; then
                echo "❌ Unknown app name: $raw" >&2
                echo "   Run with --list to see available apps." >&2
                exit 1
            fi
            SELECTED_INDICES+=("$idx")
        fi
    done
fi

# Deduplicate selected indices preserving order
UNIQUE_INDICES=()
for idx in "${SELECTED_INDICES[@]}"; do
    already=0
    if [ ${#UNIQUE_INDICES[@]} -gt 0 ]; then
        for u in "${UNIQUE_INDICES[@]}"; do
            if [ "$u" = "$idx" ]; then
                already=1
                break
            fi
        done
    fi
    if [ "$already" -eq 0 ]; then
        UNIQUE_INDICES+=("$idx")
    fi
done

# Check install directory writability (fallback to ~/Applications if /Applications is not writable)
if [ ! -w "$INSTALL_DIR" ]; then
    if [ "$INSTALL_DIR" = "/Applications" ]; then
        echo "⚠️  /Applications is not writable by current user; falling back to ~/Applications"
        INSTALL_DIR="$HOME/Applications"
        mkdir -p "$INSTALL_DIR"
    else
        mkdir -p "$INSTALL_DIR"
    fi
fi

download_release_dmg() {
    local asset="$1"
    local dest="$2"

    # 1. Prefer gh CLI if authenticated (handles both public & private repos seamlessly)
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
        if [ "$RELEASE_TAG" = "latest" ]; then
            if gh release download --repo "$REPO_SLUG" --pattern "$asset" --dir "$(dirname "$dest")" --clobber >/dev/null 2>&1; then
                [ -f "$dest" ] && return 0
            fi
        else
            if gh release download "$RELEASE_TAG" --repo "$REPO_SLUG" --pattern "$asset" --dir "$(dirname "$dest")" --clobber >/dev/null 2>&1; then
                [ -f "$dest" ] && return 0
            fi
        fi
    fi

    # 2. Direct curl download (zero API rate-limit for public repos)
    local url
    if [ "$RELEASE_TAG" = "latest" ]; then
        url="https://github.com/${REPO_SLUG}/releases/latest/download/${asset}"
    else
        url="https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}/${asset}"
    fi
    if curl -fsSL --connect-timeout 15 --max-time 180 "$url" -o "$dest" 2>/dev/null; then
        if [ -s "$dest" ]; then
            return 0
        fi
    fi
    rm -f "$dest"
    return 1
}

install_app_bundle() {
    local src_app="$1"
    local app_bundle_name="$2"
    local process_name="$3"
    local dest_app="$INSTALL_DIR/$app_bundle_name"

    if pgrep -x "$process_name" >/dev/null 2>&1; then
        echo "    Stopping running $process_name..."
        pkill -x "$process_name" || true
        sleep 0.5
    fi

    rm -rf "$dest_app"
    ditto "$src_app" "$dest_app"
    # Clear quarantine attribute so Gatekeeper won't report "damaged" on ad-hoc signed apps
    xattr -cr "$dest_app" 2>/dev/null || true
    codesign --verify --deep --strict "$dest_app"

    echo "✅ Installed: $dest_app"
    if [ "$AUTO_OPEN" -eq 1 ]; then
        open "$dest_app" || true
    fi
}

install_from_dmg() {
    local dmg_path="$1"
    local app_bundle_name="$2"
    local process_name="$3"

    local mnt="$WORK_TMP/mnt_${process_name}"
    mkdir -p "$mnt"
    hdiutil attach -nobrowse -readonly -mountpoint "$mnt" "$dmg_path" >/dev/null
    if [ ! -d "$mnt/$app_bundle_name" ]; then
        hdiutil detach "$mnt" -quiet || true
        echo "❌ Expected $app_bundle_name inside $dmg_path" >&2
        return 1
    fi
    install_app_bundle "$mnt/$app_bundle_name" "$app_bundle_name" "$process_name"
    hdiutil detach "$mnt" -quiet || true
}

check_build_deps() {
    local target="$1"
    local deps="$2"

    if ! command -v swift >/dev/null 2>&1; then
        echo "❌ Building $target from source requires Xcode Command Line Tools (xcode-select --install)." >&2
        return 1
    fi

    if [ -z "$deps" ] || [ "$deps" = "none" ]; then
        return 0
    fi

    local old_ifs="$IFS"
    IFS=','
    local dep
    for dep in $deps; do
        [ -z "$dep" ] && continue
        if ! command -v "$dep" >/dev/null 2>&1; then
            IFS="$old_ifs"
            if [ "$dep" = "go" ]; then
                echo "❌ Building $target from source requires Go (brew install go), or install via pre-built GitHub Release." >&2
            else
                echo "❌ Building $target from source requires '$dep' in PATH." >&2
            fi
            return 1
        fi
    done
    IFS="$old_ifs"
}

INSTALLED_NAMES=()

install_one() {
    local idx="$1"
    local target="${APP_IDS[$idx]}"
    local app_bundle_name="${APP_BUNDLES[$idx]}"
    local asset_name="${APP_DMGS[$idx]}"
    local process_name="${APP_PROCS[$idx]}"
    local min_macos="${APP_MIN_OS[$idx]}"
    local build_script="${APP_BUILD_SCRIPTS[$idx]}"
    local build_deps="${APP_BUILD_DEPS[$idx]}"
    local built_app="apps/${target}/dist/${app_bundle_name}"

    echo ""
    echo "=========================================="
    echo " Installing: $target ($app_bundle_name)"
    echo "=========================================="

    if [ "$MACOS_MAJOR" -lt "$min_macos" ]; then
        echo "⚠️  Skipping $target: requires macOS ${min_macos}.0+ (detected: macOS $MACOS_VER)"
        return 0
    fi

    if [ "$FROM_SOURCE" -eq 0 ]; then
        local dmg_file="$WORK_TMP/$asset_name"
        echo "==> Trying pre-built GitHub Release ($RELEASE_TAG): $asset_name..."
        if download_release_dmg "$asset_name" "$dmg_file"; then
            install_from_dmg "$dmg_file" "$app_bundle_name" "$process_name"
            INSTALLED_NAMES+=("${app_bundle_name%.app}")
            return 0
        else
            echo "⚠️  Pre-built DMG not available yet; falling back to local source build..."
        fi
    fi

    # Fallback: build from source
    ensure_repo_checkout
    check_build_deps "$target" "$build_deps"

    echo "==> Building $target from source..."
    SKIP_TESTS=1 bash "$REPO_DIR/$build_script"
    install_app_bundle "$REPO_DIR/$built_app" "$app_bundle_name" "$process_name"
    INSTALLED_NAMES+=("${app_bundle_name%.app}")
}

for idx in "${UNIQUE_INDICES[@]}"; do
    install_one "$idx"
done

echo ""
if [ ${#INSTALLED_NAMES[@]} -eq 0 ]; then
    echo "⚠️  No apps were installed (macOS version requirements not met)."
    exit 1
fi

echo "🎉 Installed ${#INSTALLED_NAMES[@]} app(s) to: $INSTALL_DIR"
LAUNCH_HINT=""
for name in "${INSTALLED_NAMES[@]}"; do
    if [ -n "$LAUNCH_HINT" ]; then
        LAUNCH_HINT="${LAUNCH_HINT} / "
    fi
    LAUNCH_HINT="${LAUNCH_HINT}open -a \"${name}\""
done
echo "   Launch with: $LAUNCH_HINT"
