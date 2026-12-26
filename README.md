# Otto

**A lightweight, native macOS menu bar utility that spots and stops lingering background processes left behind by closed apps.**

<p align="center">
  <img src="docs/screenshot.png" width="380" alt="Otto menu bar popover showing closed background processes" />
</p>

Ever closed an Electron or DMG-mounted app on macOS, seen nothing open in your Dock, and still noticed your performance cores pegged at 99%? Apps frequently leave lingering helper processes (`Helper`, `NodeService`, `chrome_crashpad_handler`, `gpu-process`) spinning invisibly in the background.

**Otto** sits quietly in your menu bar (~0.0% idle CPU, ~38 MB RAM), surfaces only the closed or windowless apps actually weighing down your Mac, explains why in plain language, and lets you quit them individually or all at once.

---

## Install

### Homebrew (Recommended)

```bash
brew install --cask brunospdev/tap/otto
```

### Direct Download

Download the latest `Otto.zip` from [GitHub Releases](https://github.com/brunospdev/otto/releases/latest), unzip it, and move `Otto.app` into `/Applications`.

> **First launch note:** Otto is ad-hoc signed with Hardened Runtime (not Apple-notarized yet). If macOS Gatekeeper warns on first open, right-click `Otto.app` → **Open**, or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/Otto.app
> ```

### Build from Source

Requires macOS 14.0+ (Sonoma or newer) and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/brunospdev/otto.git
cd otto
./Scripts/bundle-app.sh
open /Applications/Otto.app
```

*(If `/Applications` is not writable, `Scripts/bundle-app.sh` automatically installs to `~/Applications/Otto.app`.)*

---

## Highlights

- **100% Native Swift & SwiftUI** — No Electron, no background daemons, no shelling out to `ps` or `lsof`. Reads process metrics and listening TCP ports directly from Darwin's `<libproc.h>` kernel API.
- **Dev & AI-Agent Port Detection** — Uses `PROC_PIDFDSOCKETINFO` to spot detached `node`, `python`, `vite`, `bun`, and headless browser servers still holding local ports (`:3000`, `:5173`, `:8080`) after a terminal or AI agent exits.
- **Pause & Resume (`SIGSTOP` / `SIGCONT`)** — Freeze a runaway background process to `0%` CPU from the `⋯` menu without losing state, and resume it whenever you need it back.
- **Smart Grouping (including `AppTranslocation`)** — Groups scattered helper binaries (`Helper`, `Renderer`, `chrome_crashpad_handler`) back to their parent `.app`, even after a mounted DMG/translocation path disappears.
- **Zero System-Risk Defaults** — Permanently protects macOS system paths (`/System`, `/usr`, `/bin`, `/sbin`, `/Library/Apple`, `/var/db`), apps open in your Dock, and macOS app extensions (`.appex` / `LoginItems` / `XPCServices`).
- **Safe Two-Stage Termination** — Sends `SIGTERM` first, waits `1.2s`, re-verifies process identity (`UID` + `pbi_start_tvsec` + `pbi_start_tvusec`) to prevent PID-reuse races, and escalates to `SIGKILL` only for stuck survivors.
- **Proactive Alerts & Undo** — Notifies once if a hidden process sustains `>= 50%` CPU for 20s, with a one-click **Ignore** list (and instant **Undo**).
- **Automatic Localization** — Adapts automatically to macOS language settings (**English** and **Português (BR)**).

---

## Testing

Run the unit, security (TOCTOU, path traversal, bounded C-string), and live end-to-end test suite:

```bash
swift run OttoTests
```

---

## Architecture

```text
Sources/
├── OttoCore/
│   ├── LibprocSampler.swift       # Direct <libproc.h> enumeration & safe CPU delta math
│   ├── BundlePathResolver.swift   # Outer .app & AppTranslocation resolution + traversal guard
│   ├── BottleneckDetector.swift   # Multi-sample thresholds, Dock correlation & ignore store
│   ├── ProcessTerminator.swift    # TOCTOU-verified 2-stage SIGTERM -> SIGKILL cleanup
│   ├── PresentationHelpers.swift  # Menu bar state deduplication & poll cadence gate
│   ├── Localization.swift         # Automatic EN / PT-BR strings
│   └── Models.swift               # Core domain types
└── Otto/
    ├── OttoApp.swift              # NSStatusItem circular gauge & transient NSPopover
    ├── MenuBarPopoverView.swift   # Minimalist dark menu bar UI
    ├── MonitorViewModel.swift     # Adaptive 5s/2s polling, undo, notifications & Login Item
    └── Theme.swift                # Neutral dark palette & circular ring gauge
```

## Security

Otto runs completely offline with zero telemetry and zero elevated privileges. See [SECURITY.md](SECURITY.md) for the full threat model and security guarantees.

## License

Released under the [MIT License](LICENSE).
