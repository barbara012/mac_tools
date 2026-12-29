#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# GitHub Actions incremental CI & release planner for mac_tools.
#
# Responsibilities:
#   1. Determine whether this run publishes a GitHub Release (`v*` tag or manual release_tag).
#   2. Compute which apps changed since the previous release (for releases) or base commit (for PR/push).
#   3. For incremental releases, download & SHA-256/hdiutil-verify unchanged DMGs + versions.json
#      from the previous published GitHub Release BEFORE toolchain setup (so any download/verify
#      failure automatically promotes that app into `build_apps` and sets `needs_go=true` if needed).
#   4. Emit structured outputs to $GITHUB_OUTPUT.
# ==============================================================================

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/apps.manifest"
REUSE_DIR="${REUSE_DIR:-$ROOT/prev-release}"

REPO="${GITHUB_REPOSITORY:-barbara012/mac_tools}"
EVENT_NAME="${GITHUB_EVENT_NAME:-}"
REF="${GITHUB_REF:-}"
REF_NAME="${GITHUB_REF_NAME:-}"
EVENT_BEFORE="${EVENT_BEFORE:-}"
PR_BASE_SHA="${PR_BASE_SHA:-}"
INPUT_RELEASE_TAG="${INPUT_RELEASE_TAG:-}"
INPUT_FORCE_FULL_BUILD="${INPUT_FORCE_FULL_BUILD:-false}"
INPUT_APPS="${INPUT_APPS:-}"
GH_OUT="${GITHUB_OUTPUT:-}"

EFFECTIVE_RELEASE_TAG=""
case "$REF" in
    refs/tags/v*) EFFECTIVE_RELEASE_TAG="$REF_NAME" ;;
esac
if [ -z "$EFFECTIVE_RELEASE_TAG" ] && [ "$EVENT_NAME" = "workflow_dispatch" ] && [ -n "$INPUT_RELEASE_TAG" ]; then
    EFFECTIVE_RELEASE_TAG="$INPUT_RELEASE_TAG"
fi

IS_RELEASE="false"
if [ -n "$EFFECTIVE_RELEASE_TAG" ]; then
    IS_RELEASE="true"
fi

FORCE_ALL_FLAG=()
if [ "$INPUT_FORCE_FULL_BUILD" = "true" ]; then
    FORCE_ALL_FLAG=(--force-all)
fi

TMP_PLAN="$(mktemp "${TMPDIR:-/tmp}/mac_tools_plan.XXXXXX")"
TMP_RELEASES="$(mktemp "${TMPDIR:-/tmp}/mac_tools_releases.XXXXXX")"
trap 'rm -f "$TMP_PLAN" "$TMP_RELEASES"' EXIT

PREV_RELEASE_TAG=""
BASE_REF=""

if [ "$IS_RELEASE" = "true" ] && [ "$INPUT_FORCE_FULL_BUILD" != "true" ]; then
    echo "==> Looking up latest complete GitHub Release prior to '${EFFECTIVE_RELEASE_TAG}'..."
    FETCHED_RELEASES="false"
    if command -v gh >/dev/null 2>&1; then
        if gh api "repos/${REPO}/releases?per_page=20" > "$TMP_RELEASES" 2>/dev/null && [ -s "$TMP_RELEASES" ]; then
            FETCHED_RELEASES="true"
        fi
    fi
    if [ "$FETCHED_RELEASES" != "true" ]; then
        if [ -n "${GH_TOKEN:-}" ]; then
            if curl -fsSL --connect-timeout 15 --max-time 30 --retry 2 --retry-delay 2 \
                -H "Accept: application/vnd.github+json" -H "Authorization: Bearer ${GH_TOKEN}" \
                "https://api.github.com/repos/${REPO}/releases?per_page=20" -o "$TMP_RELEASES" 2>/dev/null && [ -s "$TMP_RELEASES" ]; then
                FETCHED_RELEASES="true"
            fi
        else
            if curl -fsSL --connect-timeout 15 --max-time 30 --retry 2 --retry-delay 2 \
                -H "Accept: application/vnd.github+json" \
                "https://api.github.com/repos/${REPO}/releases?per_page=20" -o "$TMP_RELEASES" 2>/dev/null && [ -s "$TMP_RELEASES" ]; then
                FETCHED_RELEASES="true"
            fi
        fi
    fi
    if [ "$FETCHED_RELEASES" = "true" ]; then
        PREV_RELEASE_TAG="$(python3 - "$EFFECTIVE_RELEASE_TAG" "$TMP_RELEASES" << 'PYEOF'
import json, sys
current_tag, releases_path = sys.argv[1], sys.argv[2]
try:
    with open(releases_path, "r", encoding="utf-8") as f:
        releases = json.load(f)
except Exception:
    sys.exit(0)
if not isinstance(releases, list):
    sys.exit(0)
for rel in releases:
    if rel.get("draft") or rel.get("prerelease"):
        continue
    tag = rel.get("tag_name") or ""
    if not tag or tag == current_tag:
        continue
    assets = {a.get("name") for a in (rel.get("assets") or [])}
    if "versions.json" in assets:
        print(tag)
        break
PYEOF
        )" || true
    fi

    if [ -n "$PREV_RELEASE_TAG" ] && git -C "$ROOT" rev-parse --verify --quiet "${PREV_RELEASE_TAG}^{commit}" >/dev/null 2>&1; then
        echo "    Found previous release baseline: ${PREV_RELEASE_TAG}"
        BASE_REF="$PREV_RELEASE_TAG"
    else
        echo "    No reusable previous release commit found; falling back to full build."
        PREV_RELEASE_TAG=""
        FORCE_ALL_FLAG=(--force-all)
    fi
elif [ "$IS_RELEASE" = "false" ]; then
    if [ "$EVENT_NAME" = "pull_request" ] && [ -n "$PR_BASE_SHA" ]; then
        BASE_REF="$PR_BASE_SHA"
    elif [ "$EVENT_NAME" = "push" ]; then
        if [ -n "$EVENT_BEFORE" ] && git -C "$ROOT" rev-parse --verify --quiet "${EVENT_BEFORE}^{commit}" >/dev/null 2>&1; then
            BASE_REF="$EVENT_BEFORE"
        elif git -C "$ROOT" rev-parse --verify --quiet "HEAD~1^{commit}" >/dev/null 2>&1; then
            BASE_REF="HEAD~1"
        fi
    elif [ "$EVENT_NAME" = "workflow_dispatch" ] && [ -z "$INPUT_APPS" ] && [ "$INPUT_FORCE_FULL_BUILD" != "true" ]; then
        if git -C "$ROOT" rev-parse --verify --quiet "HEAD~1^{commit}" >/dev/null 2>&1; then
            BASE_REF="HEAD~1"
        fi
    fi
fi

PLAN_CMD=(bash "$ROOT/scripts/detect_changed_apps.sh" --head HEAD --github-output "$TMP_PLAN")
if [ -n "$BASE_REF" ]; then
    PLAN_CMD+=(--base "$BASE_REF")
fi
if [ ${#FORCE_ALL_FLAG[@]} -gt 0 ]; then
    PLAN_CMD+=("${FORCE_ALL_FLAG[@]}")
fi
if [ -n "$INPUT_APPS" ]; then
    PLAN_CMD+=(--apps "$INPUT_APPS")
fi

"${PLAN_CMD[@]}"

BUILD_APPS="$(awk -F= '$1=="build_apps"{print $2}' "$TMP_PLAN")"
REUSE_APPS="$(awk -F= '$1=="reuse_apps"{print $2}' "$TMP_PLAN")"
BUILD_COUNT="$(awk -F= '$1=="build_count"{print $2}' "$TMP_PLAN")"
REUSE_COUNT="$(awk -F= '$1=="reuse_count"{print $2}' "$TMP_PLAN")"
NEEDS_GO="$(awk -F= '$1=="needs_go"{print $2}' "$TMP_PLAN")"
USE_REUSE_DIR="false"

# For incremental releases, download & verify reused DMGs BEFORE toolchain setup so any failure
# safely promotes the app back into BUILD_APPS (and updates NEEDS_GO accordingly).
if [ "$IS_RELEASE" = "true" ] && [ "$INPUT_FORCE_FULL_BUILD" != "true" ] && [ -n "$PREV_RELEASE_TAG" ] && [ -n "$REUSE_APPS" ]; then
    rm -rf "$REUSE_DIR"
    mkdir -p "$REUSE_DIR"

    download_release_asset() {
        local asset_name="$1"
        local out_path="$REUSE_DIR/$asset_name"
        if command -v gh >/dev/null 2>&1 \
            && gh release download "$PREV_RELEASE_TAG" --repo "$REPO" --pattern "$asset_name" --dir "$REUSE_DIR" --clobber >/dev/null 2>&1 \
            && [ -f "$out_path" ]; then
            return 0
        fi
        curl -fsSL --connect-timeout 15 --max-time 120 --retry 3 --retry-delay 2 \
            "https://github.com/${REPO}/releases/download/${PREV_RELEASE_TAG}/${asset_name}" \
            -o "$out_path" && [ -f "$out_path" ]
    }

    echo "==> Downloading versions.json from previous release ${PREV_RELEASE_TAG}..."
    if download_release_asset "versions.json"; then
        FINAL_BUILD_APPS="$BUILD_APPS"
        FINAL_REUSE_APPS=""

        for app_id in $REUSE_APPS; do
            meta_line="$(python3 - "$MANIFEST" "$REUSE_DIR/versions.json" "$app_id" << 'PYEOF'
import json, re, sys
manifest_path, versions_path, app_id = sys.argv[1:4]
m_entry = None
with open(manifest_path, "r", encoding="utf-8") as f:
    for raw in f:
        line = raw.rstrip("\r\n")
        if not line or line.startswith("#"):
            continue
        p = line.split("|")
        if len(p) == 10 and p[0] == app_id:
            m_entry = {"bundle": p[1], "dmg": p[2], "min_macos": p[5]}
            break
if not m_entry:
    sys.exit(1)
with open(versions_path, "r", encoding="utf-8") as f:
    vdata = json.load(f)
ventry = (vdata.get("apps") or {}).get(app_id)
if not isinstance(ventry, dict):
    sys.exit(1)
if ventry.get("app_bundle") != m_entry["bundle"] or ventry.get("dmg") != m_entry["dmg"] or str(ventry.get("min_macos")) != str(m_entry["min_macos"]):
    sys.exit(1)
sha = str(ventry.get("sha256") or "").strip().lower()
if not re.fullmatch(r"[0-9a-f]{64}", sha) or not str(ventry.get("version") or "").strip() or not isinstance(ventry.get("build"), int):
    sys.exit(1)
print(f"{m_entry['dmg']}\t{sha}")
PYEOF
            )" || meta_line=""

            if [ -z "$meta_line" ]; then
                echo "⚠️  ${app_id}: missing or metadata-mismatched in ${PREV_RELEASE_TAG}/versions.json — promoting to source build."
                FINAL_BUILD_APPS="${FINAL_BUILD_APPS:+${FINAL_BUILD_APPS} }${app_id}"
                continue
            fi

            dmg_name="${meta_line%%$'\t'*}"
            expected_sha="${meta_line#*$'\t'}"
            echo "==> Fetching reusable DMG ${dmg_name} from ${PREV_RELEASE_TAG}..."

            if download_release_asset "$dmg_name"; then
                actual_sha="$(shasum -a 256 "$REUSE_DIR/$dmg_name" | awk '{print $1}')"
                if [ "$actual_sha" = "$expected_sha" ] && hdiutil verify "$REUSE_DIR/$dmg_name" >/dev/null 2>&1; then
                    echo "✅ Verified reusable ${dmg_name} (${actual_sha:0:12}...)"
                    FINAL_REUSE_APPS="${FINAL_REUSE_APPS:+${FINAL_REUSE_APPS} }${app_id}"
                else
                    echo "⚠️  ${dmg_name} checksum or hdiutil verify failed — promoting ${app_id} to source build."
                    rm -f "$REUSE_DIR/$dmg_name"
                    FINAL_BUILD_APPS="${FINAL_BUILD_APPS:+${FINAL_BUILD_APPS} }${app_id}"
                fi
            else
                echo "⚠️  Failed to download ${dmg_name} from ${PREV_RELEASE_TAG} — promoting ${app_id} to source build."
                FINAL_BUILD_APPS="${FINAL_BUILD_APPS:+${FINAL_BUILD_APPS} }${app_id}"
            fi
        done

        # Recompute canonical manifest-ordered lists, counts, and needs_go
        recalc="$(python3 - "$MANIFEST" "$FINAL_BUILD_APPS" "$FINAL_REUSE_APPS" << 'PYEOF'
import sys
manifest_path, b_raw, r_raw = sys.argv[1:4]
b_set = set(b_raw.split())
r_set = set(r_raw.split())
build_list, reuse_list = [], []
needs_go = False
with open(manifest_path, "r", encoding="utf-8") as f:
    for raw in f:
        line = raw.rstrip("\r\n")
        if not line or line.startswith("#"):
            continue
        p = line.split("|")
        aid = p[0]
        deps = [d.strip() for d in p[7].split(",") if d.strip() and d.strip() != "none"]
        if aid in b_set:
            build_list.append(aid)
            if "go" in deps:
                needs_go = True
        elif aid in r_set:
            reuse_list.append(aid)
print(f"BUILD_APPS={' '.join(build_list)}")
print(f"REUSE_APPS={' '.join(reuse_list)}")
print(f"BUILD_COUNT={len(build_list)}")
print(f"REUSE_COUNT={len(reuse_list)}")
print(f"NEEDS_GO={'true' if needs_go else 'false'}")
PYEOF
        )"
        BUILD_APPS="$(printf '%s\n' "$recalc" | awk -F= '$1=="BUILD_APPS"{print $2}')"
        REUSE_APPS="$(printf '%s\n' "$recalc" | awk -F= '$1=="REUSE_APPS"{print $2}')"
        BUILD_COUNT="$(printf '%s\n' "$recalc" | awk -F= '$1=="BUILD_COUNT"{print $2}')"
        REUSE_COUNT="$(printf '%s\n' "$recalc" | awk -F= '$1=="REUSE_COUNT"{print $2}')"
        NEEDS_GO="$(printf '%s\n' "$recalc" | awk -F= '$1=="NEEDS_GO"{print $2}')"
        if [ "$REUSE_COUNT" -gt 0 ]; then
            USE_REUSE_DIR="true"
        fi
    else
        echo "⚠️  Could not download versions.json from ${PREV_RELEASE_TAG}; falling back to full build."
        bash "$ROOT/scripts/detect_changed_apps.sh" --force-all --github-output "$TMP_PLAN"
        BUILD_APPS="$(awk -F= '$1=="build_apps"{val=$2} END{print val}' "$TMP_PLAN")"
        REUSE_APPS=""
        BUILD_COUNT="$(awk -F= '$1=="build_count"{val=$2} END{print val}' "$TMP_PLAN")"
        REUSE_COUNT="0"
        NEEDS_GO="$(awk -F= '$1=="needs_go"{val=$2} END{print val}' "$TMP_PLAN")"
        USE_REUSE_DIR="false"
    fi
fi

echo "==> Final CI execution plan:"
echo "    is_release=${IS_RELEASE} release_tag=${EFFECTIVE_RELEASE_TAG:-<none>} prev_release_tag=${PREV_RELEASE_TAG:-<none>}"
echo "    use_reuse_dir=${USE_REUSE_DIR} build_count=${BUILD_COUNT} reuse_count=${REUSE_COUNT} needs_go=${NEEDS_GO}"
echo "    build_apps=${BUILD_APPS:-<none>}"
echo "    reuse_apps=${REUSE_APPS:-<none>}"

if [ -n "$GH_OUT" ]; then
    {
        echo "is_release=${IS_RELEASE}"
        echo "release_tag=${EFFECTIVE_RELEASE_TAG}"
        echo "prev_release_tag=${PREV_RELEASE_TAG}"
        echo "use_reuse_dir=${USE_REUSE_DIR}"
        echo "build_apps=${BUILD_APPS}"
        echo "reuse_apps=${REUSE_APPS}"
        echo "build_count=${BUILD_COUNT}"
        echo "reuse_count=${REUSE_COUNT}"
        echo "needs_go=${NEEDS_GO}"
    } >> "$GH_OUT"
fi
