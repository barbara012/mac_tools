#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# mac_tools — One-line installer for LunaCal, CleanLens, and 冰美式 (IcedAmericano)
# Designed for both humans and AI coding agents.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash
#   bash install.sh [options] [all | lunacal | cleanlens | iced-americano ...]
#
# Options:
#   --from-source     Force local source build instead of downloading GitHub Release DMGs
#   --version <tag>   Download a specific GitHub Release tag (default: latest)
#   --dir <path>      Target install directory (default: /Applications, fallback ~/Applications)
#   --open            Launch installed app(s) after installation
#   --help            Show this help message
# ==============================================================================

REPO_SLUG="barbara012/mac_tools"
REPO_HTTPS="https://github.com/${REPO_SLUG}.git"
REPO_SSH="git@github.com:${REPO_SLUG}.git"

FROM_SOURCE=0
RELEASE_TAG="latest"
INSTALL_DIR="/Applications"
AUTO_OPEN=0
TARGETS=()

usage() {
    cat <<'EOF'
Usage: install.sh [options] [all | lunacal | cleanlens | iced-americano ...]

Options:
  --from-source       Build from source locally instead of downloading Release DMGs
  --version <tag>     Install a specific GitHub Release tag (e.g. v1.0.0; default: latest)
  --dir <path>        Install destination directory (default: /Applications)
  --open              Launch installed app(s) after install
  -h, --help          Show help

Examples:
  bash install.sh                       # Install all 3 apps
  bash install.sh lunacal cleanlens     # Install specific apps
  bash install.sh --from-source lunacal # Build & install LunaCal from source
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --from-source) FROM_SOURCE=1; shift ;;
        --version)     RELEASE_TAG="${2:?Missing tag after --version}"; shift 2 ;;
        --dir)         INSTALL_DIR="${2:?Missing path after --dir}"; shift 2 ;;
        --open)        AUTO_OPEN=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        all|ALL)       TARGETS+=("lunacal" "cleanlens" "iced-americano"); shift ;;
        lunacal|LunaCal|日历)
                       TARGETS+=("lunacal"); shift ;;
        cleanlens|CleanLens|清理)
                       TARGETS+=("cleanlens"); shift ;;
        iced-americano|icedamericano|IcedAmericano|冰美式)
                       TARGETS+=("iced-americano"); shift ;;
        *)
            echo "❌ Unknown argument or app name: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [ ${#TARGETS[@]} -eq 0 ]; then
    TARGETS=("lunacal" "cleanlens" "iced-americano")
fi

# Deduplicate targets preserving order
UNIQUE_TARGETS=()
for t in "${TARGETS[@]}"; do
    already=0
    for u in "${UNIQUE_TARGETS[@]:-}"; do
        if [ "$u" = "$t" ]; then already=1; break; fi
    done
    if [ "$already" -eq 0 ]; then UNIQUE_TARGETS+=("$t"); fi
done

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
if [ "$MACOS_MAJOR" -lt 14 ]; then
    echo "❌ Requires macOS 14.0+ (detected: macOS $MACOS_VER)." >&2
    exit 1
fi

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

WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/mac_tools_install.XXXXXX")"
REPO_DIR=""
cleanup() {
    rm -rf "$WORK_TMP"
}
trap cleanup EXIT

# Detect if script is already running inside a local mac_tools checkout
SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [ -d "$SCRIPT_DIR/apps/lunacal" ] && [ -d "$SCRIPT_DIR/apps/cleanlens" ]; then
        REPO_DIR="$SCRIPT_DIR"
    fi
fi

ensure_repo_checkout() {
    if [ -n "$REPO_DIR" ] && [ -d "$REPO_DIR/apps" ]; then
        return 0
    fi
    REPO_DIR="$WORK_TMP/mac_tools"
    echo "==> Cloning ${REPO_SLUG} for source build..."
    if git clone --depth 1 "$REPO_HTTPS" "$REPO_DIR" 2>/dev/null; then
        return 0
    fi
    echo "    HTTPS clone failed (private repo?), trying SSH (${REPO_SSH})..."
    if git clone --depth 1 "$REPO_SSH" "$REPO_DIR"; then
        return 0
    fi
    echo "❌ Failed to clone repository via HTTPS or SSH." >&2
    return 1
}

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

    # Gracefully stop running process before replacing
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

install_one() {
    local target="$1"
    local asset_name app_bundle_name process_name min_macos build_script built_app

    case "$target" in
        lunacal)
            asset_name="LunaCal-arm64.dmg"
            app_bundle_name="LunaCal.app"
            process_name="LunaCal"
            min_macos=14
            build_script="apps/lunacal/scripts/bundle_app.sh"
            built_app="apps/lunacal/dist/LunaCal.app"
            ;;
        cleanlens)
            asset_name="CleanLens-arm64.dmg"
            app_bundle_name="CleanLens.app"
            process_name="CleanLens"
            min_macos=14
            build_script="apps/cleanlens/scripts/bundle_app.sh"
            built_app="apps/cleanlens/dist/CleanLens.app"
            ;;
        iced-americano)
            asset_name="IcedAmericano-arm64.dmg"
            app_bundle_name="冰美式.app"
            process_name="IcedAmericano"
            min_macos=15
            build_script="apps/iced-americano/scripts/build_app.sh"
            built_app="apps/iced-americano/dist/冰美式.app"
            ;;
    esac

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
            return 0
        else
            echo "⚠️  Pre-built DMG not available yet; falling back to local source build..."
        fi
    fi

    # Fallback: build from source
    ensure_repo_checkout
    if [ "$target" = "iced-americano" ] && ! command -v go >/dev/null 2>&1; then
        echo "❌ Building 冰美式 from source requires Go 1.24+ (brew install go), or wait for GitHub Release DMG." >&2
        return 1
    fi
    if ! command -v swift >/dev/null 2>&1; then
        echo "❌ Building from source requires Xcode Command Line Tools (xcode-select --install)." >&2
        return 1
    fi

    echo "==> Building $target from source..."
    SKIP_TESTS=1 bash "$REPO_DIR/$build_script"
    install_app_bundle "$REPO_DIR/$built_app" "$app_bundle_name" "$process_name"
}

for t in "${UNIQUE_TARGETS[@]}"; do
    install_one "$t"
done

echo ""
echo "🎉 All requested apps installed to: $INSTALL_DIR"
echo "   Launch with: open -a LunaCal / open -a CleanLens / open -a 冰美式"
