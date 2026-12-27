#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Incremental CI planner for mac_tools (manifest-driven).
# Compares <base>..<head> against apps.manifest to decide which apps need
# building & testing, which unchanged apps can be reused from a prior release,
# and whether Go toolchain setup is needed.
#
# Usage:
#   bash scripts/detect_changed_apps.sh [--base <ref>] [--head <ref>]
#       [--force-all] [--apps "id1 id2"] [--github-output <file>]
# ==============================================================================

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/apps.manifest"

BASE_REF=""
HEAD_REF="HEAD"
FORCE_ALL=0
EXPLICIT_APPS=""
GITHUB_OUTPUT_FILE=""

while [ $# -gt 0 ]; do
    case "$1" in
        --base)          BASE_REF="${2:-}"; shift 2 ;;
        --head)          HEAD_REF="${2:-HEAD}"; shift 2 ;;
        --force-all)     FORCE_ALL=1; shift ;;
        --apps)          EXPLICIT_APPS="${2:-}"; shift 2 ;;
        --github-output) GITHUB_OUTPUT_FILE="${2:-}"; shift 2 ;;
        -h|--help)
            echo "Usage: bash scripts/detect_changed_apps.sh [--base <ref>] [--head <ref>] [--force-all] [--apps \"id1 id2\"] [--github-output <file>]"
            exit 0
            ;;
        *)
            echo "❌ Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

python3 - "$ROOT" "$MANIFEST" "$BASE_REF" "$HEAD_REF" "$FORCE_ALL" "$EXPLICIT_APPS" "$GITHUB_OUTPUT_FILE" << 'PYEOF'
import os
import subprocess
import sys

root, manifest_path, base_ref, head_ref, force_all_str, explicit_apps_str, gh_out_path = sys.argv[1:8]
force_all = force_all_str == "1"


def parse_manifest_lines(lines):
    entries = []
    for raw in lines:
        line = raw.rstrip("\r\n")
        if not line or line.startswith("#"):
            continue
        parts = line.split("|")
        if len(parts) != 10:
            raise SystemExit(f"❌ Invalid manifest line: {line}")
        entries.append({
            "id": parts[0],
            "app_bundle": parts[1],
            "dmg_name": parts[2],
            "vol_name": parts[3],
            "process_name": parts[4],
            "min_macos": parts[5],
            "build_script": parts[6],
            "build_deps": [d.strip() for d in parts[7].split(",") if d.strip() and d.strip() != "none"],
            "aliases": parts[8],
            "summary": parts[9],
        })
    return entries


def git_run(*args, check=False):
    return subprocess.run(
        ["git", "-C", root, *args],
        capture_output=True,
        text=True,
        check=check,
    )


with open(manifest_path, "r", encoding="utf-8") as f:
    manifest = parse_manifest_lines(f.readlines())

manifest_by_id = {e["id"]: e for e in manifest}
all_ids = [e["id"] for e in manifest]

build_ids = []
reason_by_id = {}

if explicit_apps_str.strip():
    requested = [tok.strip() for tok in explicit_apps_str.replace(",", " ").split() if tok.strip()]
    unknown = [tok for tok in requested if tok not in manifest_by_id]
    if unknown:
        raise SystemExit(f"❌ Unknown app id(s) in --apps: {', '.join(unknown)}")
    for app_id in all_ids:
        if app_id in requested:
            build_ids.append(app_id)
            reason_by_id[app_id] = "explicit"
elif force_all:
    build_ids = list(all_ids)
    for app_id in build_ids:
        reason_by_id[app_id] = "force-all"
else:
    # Verify base_ref resolves to a real commit (not empty, not all-zero SHA)
    valid_base = False
    if base_ref and set(base_ref) != {"0"}:
        res = git_run("rev-parse", "--verify", "--quiet", f"{base_ref}^{{commit}}")
        valid_base = (res.returncode == 0)

    if not valid_base:
        build_ids = list(all_ids)
        for app_id in build_ids:
            reason_by_id[app_id] = "no-valid-base"
    else:
        diff_res = git_run("diff", "--name-only", base_ref, head_ref)
        if diff_res.returncode != 0:
            build_ids = list(all_ids)
            for app_id in build_ids:
                reason_by_id[app_id] = "git-diff-fallback"
        else:
            changed_files = [ln.strip() for ln in diff_res.stdout.splitlines() if ln.strip()]

            # Also compare manifest build/packaging fields against base_ref:apps.manifest
            base_manifest_by_id = {}
            show_res = git_run("show", f"{base_ref}:apps.manifest")
            if show_res.returncode == 0:
                try:
                    base_manifest_by_id = {
                        e["id"]: e for e in parse_manifest_lines(show_res.stdout.splitlines())
                    }
                except SystemExit:
                    base_manifest_by_id = {}

            packaging_fields = ("app_bundle", "dmg_name", "vol_name", "min_macos", "build_script")

            for entry in manifest:
                app_id = entry["id"]
                prefix = f"apps/{app_id}/"
                if any(path.startswith(prefix) for path in changed_files):
                    build_ids.append(app_id)
                    reason_by_id[app_id] = "source-changed"
                    continue

                prev = base_manifest_by_id.get(app_id)
                if prev is None:
                    build_ids.append(app_id)
                    reason_by_id[app_id] = "new-in-manifest"
                    continue

                if any(prev.get(k) != entry.get(k) for k in packaging_fields):
                    build_ids.append(app_id)
                    reason_by_id[app_id] = "manifest-metadata-changed"

reuse_ids = [app_id for app_id in all_ids if app_id not in build_ids]
needs_go = any("go" in manifest_by_id[app_id]["build_deps"] for app_id in build_ids)

print(f"==> Incremental build plan (base={base_ref or '<none>'}, head={head_ref}):")
if build_ids:
    details = ", ".join(f"{aid} ({reason_by_id.get(aid, 'changed')})" for aid in build_ids)
    print(f"    Build ({len(build_ids)}/{len(all_ids)}): {details}")
else:
    print(f"    Build (0/{len(all_ids)}): none")
if reuse_ids:
    print(f"    Reuse ({len(reuse_ids)}/{len(all_ids)}): {', '.join(reuse_ids)}")
print(f"    Needs Go toolchain: {'true' if needs_go else 'false'}")

if gh_out_path:
    with open(gh_out_path, "a", encoding="utf-8") as out:
        out.write(f"build_apps={' '.join(build_ids)}\n")
        out.write(f"reuse_apps={' '.join(reuse_ids)}\n")
        out.write(f"build_count={len(build_ids)}\n")
        out.write(f"reuse_count={len(reuse_ids)}\n")
        out.write(f"needs_go={'true' if needs_go else 'false'}\n")
PYEOF
