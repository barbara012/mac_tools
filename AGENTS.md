# AI Agent Installation Guide (`mac_tools`)

This repository contains 3 native Apple Silicon (`arm64`) macOS apps:
- `lunacal` -> `LunaCal.app` (macOS 14.0+, Swift/SwiftUI menu bar lunar calendar + async EventKit)
- `cleanlens` -> `CleanLens.app` (macOS 14.0+, Swift/SwiftUI disk & app uninstaller)
- `iced-americano` -> `冰美式.app` (macOS 15.0+, Swift/SwiftUI + Go mihomo proxy client)

## Recommended Non-Interactive Installation (for AI Agents)

1. **Check architecture & OS first**:
   ```bash
   uname -m && sw_vers -productVersion
   ```
   Requires `arm64` and macOS 14.0+ (macOS 15.0+ for `iced-americano`).

2. **Run `install.sh`** (idempotent, handles downloading from GitHub Releases via `gh` or `curl`, automatically falls back to local source build if Releases are unavailable, stops existing processes, copies to `/Applications`, clears `com.apple.quarantine` via `xattr -cr`, and verifies `codesign`):
   - **If you already cloned this repo**:
     ```bash
     bash install.sh all
     # or specific app(s):
     bash install.sh lunacal
     bash install.sh cleanlens
     bash install.sh iced-americano
     ```
   - **If installing remotely (public repo)**:
     ```bash
     curl -fsSL https://raw.githubusercontent.com/barbara012/mac_tools/main/install.sh | bash -s -- all
     ```
   - **If repo is private (use SSH clone)**:
     ```bash
     git clone --depth 1 git@github.com:barbara012/mac_tools.git /tmp/mac_tools && bash /tmp/mac_tools/install.sh all && rm -rf /tmp/mac_tools
     ```

3. **Optional flags**:
   - `--from-source`: skip GitHub Releases and compile locally (requires Xcode CLI tools; `iced-americano` also requires `go >= 1.24`).
   - `--version v1.0.0`: pin a specific GitHub Release tag.
   - `--dir ~/Applications`: override install destination (default `/Applications`, auto-falls back to `~/Applications` if unwritable).
   - `--open`: automatically launch installed app(s).

4. **Post-install verification**:
   ```bash
   codesign --verify --deep --strict /Applications/LunaCal.app /Applications/CleanLens.app /Applications/冰美式.app
   ```
   Then launch the requested app(s) with:
   ```bash
   open -a LunaCal
   open -a CleanLens
   open -a 冰美式
   ```
