# AI Agent Guide (`mac_tools`)

This repository is a pluggable monorepo of native Apple Silicon (`arm64`) macOS utility apps.
**Single Source of Truth**: [`apps.manifest`](apps.manifest) registers every tool in the repo. `install.sh`, `scripts/package_all.sh`, and `.github/workflows/release.yml` all read from `apps.manifest` automatically.

---

## Part 1 — Installing Tools (For Colleagues' AI Agents)

1. **Check architecture & macOS version**:
   ```bash
   uname -m && sw_vers -productVersion
   ```
   Requires Apple Silicon (`arm64`). Minimum macOS version varies per app (see `--list`).

2. **Discover available tools & local install status**:
   - **Public remote**:
     ```bash
     curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- --list
     ```
   - **Local checkout**:
     ```bash
     bash install.sh --list
     ```

3. **Install or update tools** (`install.sh` is idempotent: downloads pre-built GitHub Release `.dmg` via `gh` or `curl`, auto-falls back to local source build if unavailable, stops running processes, copies to `/Applications`, clears `com.apple.quarantine` via `xattr -cr`, and verifies `codesign`):
   - **Install all tools**:
     ```bash
     curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash
     ```
   - **Install specific tool(s)** (accepts canonical ID, app name, or Chinese alias from `apps.manifest`):
     ```bash
     curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- lunacal cleanlens
     ```
   - **From a local clone (or private fork via SSH)**:
     ```bash
     git clone --depth 1 git@github.com:barbara012/mac_tools.git /tmp/mac_tools && bash /tmp/mac_tools/install.sh all && rm -rf /tmp/mac_tools
     ```

4. **Useful `install.sh` flags**:
   - `--list`: print all registered tools and whether each is installed locally.
   - `--from-source`: compile locally instead of downloading Release DMGs.
   - `--version <tag>`: install a specific GitHub Release tag (e.g. `--version v1.0.1`).
   - `--dir <path>`: override destination directory (default `/Applications`, auto-falls back to `~/Applications`).
   - `--open`: launch each installed app immediately after installation.

---

## Part 2 — Adding a New Tool (For Maintainers & AI Agents)

When creating and integrating a new macOS utility into `mac_tools`, follow this exact contract so zero changes are needed in `install.sh`, `scripts/package_all.sh`, or `.github/workflows/release.yml`:

### 1. Directory Layout
Create `apps/<id>/` (lowercase kebab-case `<id>`, e.g. `apps/clipvault/`):
```text
apps/<id>/
├── Package.swift                  # SwiftPM manifest (arm64 macOS target + unit test target)
├── Sources/<TargetName>/          # App source code
├── Tests/<TargetName>Tests/       # Unit tests (run during CI & local packaging)
├── assets/                        # Optional self-contained assets (never reference external paths)
└── scripts/
    ├── bundle_app.sh              # Required build & signing entry point
    └── generate_icon.swift        # Optional pure-Swift .icns generator (no iconutil dependency)
```

### 2. Build Script Contract (`apps/<id>/scripts/bundle_app.sh`)
Your build script MUST satisfy all of the following:
- **Zero hardcoded personal paths**: resolve paths strictly relative to `PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"`.
- **Respect `SKIP_TESTS=1`**: run `swift test --disable-sandbox` by default, skip only when `SKIP_TESTS=1`.
- **Size & release optimization**: compile arm64 release (`swift build -c release --disable-sandbox --arch arm64 -Xswiftc -Osize -Xlinker -dead_strip`), strip symbols (`strip -u -r ...`), avoid shipping redundant `.bundle` duplicates when resources are copied into `Contents/Resources/` (never evaluate `Bundle.module` if the SwiftPM bundle was removed).
- **Output path**: assemble the final bundle at `apps/<id>/dist/<AppBundle>.app` with a valid `Contents/Info.plist` (`CFBundleShortVersionString`, `CFBundleExecutable`, `LSMinimumSystemVersion`).
- **Self-contained signing**: run `codesign --force --deep --sign - "$APP_DIR"` and `codesign --verify --deep --strict "$APP_DIR"`.
- **Pure-Swift `.icns` icon**: generate `.icns` directly in Swift (or bundle an image under `apps/<id>/assets/`) so it works both in sandboxes and on CI runners without external tools.

### 3. Register in `apps.manifest` (1 Line)
Append one line to [`apps.manifest`](apps.manifest) using 10 `|`-separated fields:
```text
id|app_bundle|dmg_name|vol_name|process_name|min_macos|build_script|build_deps|aliases|summary
```
- `dmg_name` **MUST** be ASCII-only (`[a-zA-Z0-9._-]`, ending in `-arm64.dmg`) for clean GitHub Release URLs.
- `build_deps` is `none` for pure Swift apps, or comma-separated extra CLIs (e.g. `go`).
- `aliases` are comma-separated lookup names (include English & Chinese keywords for `install.sh`).
- Also add a row for the new app in [`README.md`](README.md).

### 4. Local Verification Checklist (Required Before Commit)
```bash
bash scripts/package_all.sh --check          # Validates manifest, bash syntax, and zero personal paths
bash install.sh --list                       # Verifies new app appears in catalog
bash apps/<id>/scripts/bundle_app.sh         # Runs unit tests, builds, signs & verifies the .app
```

### 5. Release Procedure
Always push commits to `main` first, then push the release tag separately so GitHub Actions reliably triggers the Release workflow:
```bash
git push origin main
git tag -a v1.1.0 -m "Release v1.1.0: add <NewApp>"
git push origin v1.1.0
```
