# AI Agent Guide (`mac_tools`)

This repository is a pluggable monorepo of native Apple Silicon (`arm64`) macOS utility apps.
**Single Source of Truth**: [`apps.manifest`](apps.manifest) registers every tool in the repo. `install.sh`, `scripts/package_all.sh`, and `.github/workflows/release.yml` all read from `apps.manifest` automatically.

---

## Part 1 — Installing Tools (For AI Agents)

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

### 5. Release Procedure (Incremental CI)
Always push commits to `main` first, then push the release tag separately so GitHub Actions reliably triggers the Release workflow:
```bash
git push origin main
git tag -a v1.1.0 -m "Release v1.1.0: add <NewApp>"
git push origin v1.1.0
```
- **Fast Preflight, Dual-Pool Failover & Incremental macOS Release CI**: `.github/workflows/release.yml` runs static manifest/script checks on `ubuntu-latest` (`preflight`) first so `push` to `main` finishes in seconds without requesting a macOS runner (eliminating duplicate macOS queue contention when pushing `main` followed by a `v*` tag). Scarce macOS arm64 runners are only requested for `v*` release tags, `pull_request` diffs that touch at least one app, or explicit `workflow_dispatch` runs (defaulting to `macos-15` with automatic failover to `macos-26` if the primary runner pool fails to acquire a VM, without re-running real code failures). Shared build/release steps live in `.github/actions/build-macos/action.yml`. On release tags, `scripts/detect_changed_apps.sh` and `scripts/prepare_incremental_ci.sh` compile & test only changed apps (skipping Go setup if `iced-americano` did not change), while unchanged apps reuse SHA-256 + `hdiutil`-verified `.dmg` assets from the previous GitHub Release so `releases/latest`, `MacTools-arm64.zip`, `SHA256SUMS.txt`, and `versions.json` always stay complete.

---

## Part 3 — Unified Visual & UX Design Standard (Mandatory for All Tools)

Every macOS utility in `mac_tools` MUST share the exact same high-legibility dual-mode visual language:

### 1. Opaque Surfaces First (Zero Background Bleed-Through)
- **Never** leave menu-bar popovers (`NSPopover`) or floating panels with `.clear` / translucent `NSVisualEffectView` backdrops where dark videos or busy webpages behind the window muddy text contrast.
- Always fill popover & window roots with a **solid opaque canvas** (`.ignoresSafeArea()`) and group content into **elevated opaque cards** separated by breathing space (`8–12pt`) instead of raw horizontal divider lines:
  - **Dark Mode (Apple Pro Dark — Reference: CleanLens)**:
    - Base canvas: `#18181A` (`rgb(0.094, 0.094, 0.102)`)
    - Card surface: `#212124` (`rgb(0.130, 0.130, 0.141)`)
    - Recessed track/well: `white.opacity(0.055)`
    - Active control pill: `white.opacity(0.14–0.15)`
    - Outer card hairline: `white.opacity(0.06)` at `0.5pt` (outer cards only; zero wireframe button cages)
  - **Light Mode (Crisp Alabaster — Reference: LunaCal)**:
    - Base canvas: `#F3F4F5` (`rgb(0.953, 0.955, 0.962)`)
    - Card surface: `#FFFFFF` (pure opaque white with whisper-soft shadow `black.opacity(0.03–0.04)`)
    - Recessed track/well: `black.opacity(0.045)`
    - Active control thumb: `#FFFFFF`
    - Outer card hairline: `black.opacity(0.07)` at `0.5pt`

### 2. Disciplined Semantic Palette & Mode-Aware Text Contrast
- **Primary Accent / Healthy / CTA**:
  - CTA fill (with crisp white label): `#28B751` (`rgb(0.157, 0.718, 0.318)`)
  - Dark Mode text / badge / indicator: Apple Safe Green `#30D158` (`rgb(0.188, 0.820, 0.345)`)
  - Light Mode text / badge / indicator: Deep Emerald `#148A38` (`rgb(0.078, 0.541, 0.220)`) — never place bright neon `#30D158` text on pale light backgrounds.
- **Secondary Accent / Review / Upload / Festivals**:
  - Dark Mode: Warm Amber `#FE9B2A` (`rgb(0.996, 0.608, 0.165)`)
  - Light Mode: Deep Amber `#C86A08` (`rgb(0.784, 0.416, 0.031)`)
- **Destructive / Timeout / Statutory Holiday**:
  - Dark Mode: Calm Red `#EB453D` (`rgb(0.920, 0.270, 0.240)`)
  - Light Mode: Deep Red `#D12E29` (`rgb(0.820, 0.180, 0.160)`)
- Avoid electric blue (`#007AFF`) gradient walls, colored drop shadows, and excess inner borders.

### 3. In-App 1-Click Updates & CI Compatibility
- Every app integrates the zero-dependency CDN updater (`versions.json` from `releases/latest/download/versions.json`), with a standalone update window and `beforeTerminate` cleanup hook.
- Avoid `private let`/`private var` stored properties with default values on non-private `struct`s that rely on synthesized memberwise `init` across files (breaks Swift 6.0/6.1 CI runners). Use `private func` or an explicit `init`.
