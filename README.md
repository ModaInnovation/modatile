<h1 align="center">
  <img src="Resources/modaTile.png" width="80" alt="modaTile app icon"><br>
  modaTile
</h1>

<p align="center">
  <strong>Free, open-source Rectangle &amp; Magnet alternative for Apple Silicon Macs</strong><br>
  Drag-to-snap, keyboard tiling, custom split-tree layouts, multi-display groups, window-group recall, and workspace profiles — built natively in Swift.
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-blue.svg" alt="License: Apache 2.0"></a>
  <a href="#requirements--installation"><img src="https://img.shields.io/badge/macOS-15%2B_Apple_Silicon-black.svg" alt="macOS 15+ Apple Silicon"></a>
  <a href="https://modainnovation.com/downloads/modatile"><img src="https://img.shields.io/badge/Download-macOS_App-2ea44f.svg" alt="Download modaTile for macOS"></a>
  <a href="https://github.com/ModaInnovation/modatile/actions/workflows/macos.yml"><img src="https://github.com/ModaInnovation/modatile/actions/workflows/macos.yml/badge.svg" alt="macOS CI Status"></a>
</p>

<p align="center">
  <a href="https://modainnovation.com/downloads/modatile"><strong>Download for Mac</strong></a> ·
  <a href="https://modainnovation.com/modatile">Product Page &amp; Interactive Demo</a> ·
  <a href="https://modainnovation.com/compare/rectangle-alternative">Rectangle &amp; Magnet Comparison</a> ·
  <a href="https://github.com/ModaInnovation/modatile/releases/latest">Releases</a> ·
  <a href="README.zh-CN.md" lang="zh-CN">简体中文</a>
</p>

<p align="center">
  <img src="Docs/layouts-en.webp" width="560" alt="modaTile showing a window placed in the left two-thirds of a display alongside its top layout strip.">
</p>

<p align="center">
  <a href="#why-modatile">Why modaTile</a> ·
  <a href="#key-features">Key Features</a> ·
  <a href="#keyboard-shortcuts">Shortcuts</a> ·
  <a href="#comparison">Comparison</a> ·
  <a href="#requirements--installation">Installation</a> ·
  <a href="#build-from-source-privacy--license">Build &amp; Privacy</a> ·
  <a href="#part-of-the-moda-innovation-suite">Moda Suite</a>
</p>

---

**modaTile** is a free, open-source macOS window manager (Apache 2.0) written in native Swift, AppKit, and SwiftUI for **Apple Silicon Macs running macOS 15 (Sequoia) or later**. It combines familiar edge snapping and keyboard shortcuts with a visual top layout strip, custom split-tree templates, multi-display groups, window-group recall, persistent workspace profiles, and native automation—without a paid Pro tier or telemetry.

## Why modaTile

macOS window management often forces a tradeoff between basic single-window snappers and paid Pro upgrades for multi-window or multi-display workflows:

- **More than single-window snapping**: Drag windows to screen edges or corners, drop them onto a customizable top layout strip, compare two windows side by side, or arrange multiple windows at once and bring that group back together with `⌃⌥R`.
- **Custom layouts included for free**: Build arbitrary split-tree templates with percentage or fixed-point dividers, export/import versioned JSON files, and save persistent per-app workspace profiles—no paywall.
- **Multi-display native**: Move windows across displays with proportional scaling, combine monitors into saved Display Groups, or span a single layout canvas across adjacent screens.
- **Automation-ready and 100% local**: Control snapping, templates, workspaces, and undo via Apple Shortcuts or the `modatile://` URL scheme. Zero telemetry, no account required, open source under Apache 2.0.

## Key Features

### Drag-to-Snap & Visual Top Layout Strip

- **Edge & corner snapping**: Drag a window to the left, right, or bottom edge for halves, any corner for quarters, or the top edge beside the strip to fill. Internal seams between adjacent monitors are ignored automatically so dragging across displays never snags.
- **Top layout drop strip**: Start dragging a window and the strip appears at the top of the display, ready to drop into built-in presets, custom templates, or display groups. Edge snapping keeps working alongside it. Choose **Automatic** (default), **Shift**, **Control**, **Command**, or **Off** in **Settings → Layouts**. Turn off **Always show top strip on drag** to show it only at the top center.
- **16 built-in zone positions + Center**: Covers **Halves**, **Wide left** (⅔ / ⅓), **Wide right** (⅓ / ⅔), **Thirds** (first, center, last), **Stack** (top/bottom—automatically prioritized on portrait displays), **Quarters**, **Fill**, and **Center** (70% × 80%).
- **Configurable window spacing**: Adjust inner and outer gaps from `0` to `32 pt` (default `10 pt`, with **None** `0`, **Compact** `6`, **Standard** `10`, and **Relaxed** `20` presets).
- **Menu bar quick popover**: One-click 3-row visual tiling grid, quick templates, saved workspace profiles, one-click workspace capture, and group/undo controls.
- **Real-world app polish**: Supports dragging from the blank left sidebar in WeChat (`com.tencent.xinWeChat`), detects macOS Sequoia's native edge-drag tiling during onboarding so you can avoid duplicate snap outlines, and preserves manually moved windows during undo.

### Keyboard Shortcuts

All 21 global shortcuts are customizable in **Settings → Shortcuts** (with one-click **Restore defaults**):

| Group | Action | Default Shortcut |
| :--- | :--- | :--- |
| **Basic tiling** | Left half (press repeatedly within 1.5 s to cycle `1/2 → 2/3 → 1/3`) | `⌃⌥←` |
| | Right half (press repeatedly within 1.5 s to cycle `1/2 → 2/3 → 1/3`) | `⌃⌥→` |
| | Top half / Bottom half | `⌃⌥↑` / `⌃⌥↓` |
| | Fill / Center / Restore original size | `⌃⌥↩` / `⌃⌥C` / `⌃⌥⌫` |
| **Thirds & ultrawide** | First third / Center third / Last third | `⌃⌥D` / `⌃⌥V` / `⌃⌥G` |
| | Left ⅔ / Right ⅔ | `⌃⌥⇧←` / `⌃⌥⇧→` |
| **Quarters & displays** | Top left / Top right / Bottom left / Bottom right | `⌃⌥U` / `⌃⌥I` / `⌃⌥J` / `⌃⌥K` |
| | Move to previous / next display (proportional scaling) | `⌃⌥⌘←` / `⌃⌥⌘→` |
| **Panels & undo** | Open layout panel (`Tab` to compare, `L` to arrange, `Esc` to cancel) | `⌃⌥T` |
| | Return to last window group | `⌃⌥R` |
| | Undo last placement / end comparison (up to 10 steps) | `⌃⌥Z` |

### Custom Layout Templates & JSON Transfer

<p align="center">
  <img src="Docs/custom-en.webp" width="560" alt="The Development template with a 70% left pane and a right column split 40% above and 60% below.">
</p>

- **Visual split-tree editor**: In **Settings → Custom → Templates**, split any zone horizontally or vertically, drag dividers (with magnetic snapping at 33%, 50%, and 67%), set exact percentages or fixed sizes in points for either side, swap branches, or merge.
- **Built-in Development template**: Starts with a `70%` left pane and a right column split `40%` above and `60%` below.
- **Shareable JSON import & export**: Export and import versioned JSON bundles (`schemaVersion: 1`, up to 256 KB / 64 templates / 32 zones per template). Imports validate coordinates, partition trees, and non-overlapping bounds, and rename duplicates automatically instead of overwriting existing or built-in templates.
- **Curate your top strip**: In **Settings → Layouts → Choose layouts…**, pick which presets, custom templates, and display groups appear in the top drop strip.

### Multi-Display Groups & Spanning Canvases

<p align="center">
  <img src="Docs/groups-en.webp" width="560" alt="Example Office display group combining a MacBook Pro with two stacked external displays, each assigned its own layout.">
</p>

- **Saved display groups**: In **Settings → Custom → Display groups**, select connected screens, label them, and assign a template or Fill to each. Identical monitor models are matched by their relative spatial order when reconnected in the same orientation, alongside system display UUID matching.
- **Instant multi-screen boards**: Press `⌃⌥T`, then `L` to choose a saved Display Group, **All displays** (applies the active template to every screen), or **One per display**.
- **Cross-display spanning canvases**: Mark adjacent monitors as **Span** to apply a single template across a continuous horizontal or vertical strip (requires macOS **Displays have separate Spaces** turned off; independent per-display layouts work with either setting).
- **Resilient disconnect & undo**: Unplugging or waking a monitor refreshes connected displays automatically. Undoing a multi-display group restores online screens immediately and retains disconnected windows in the undo record so pressing `⌃⌥Z` again after reconnecting finishes the restore.

### Window Groups, Side-by-Side Comparison & Open-Zone Suggestions

- **Compare two windows** (`⌃⌥T` → `Tab`): Pair your active window with another window on the same display and desktop (including separate documents of the same app), preview splits sized for both windows' minimums, hover to outline candidates, or click **Identify…** for duplicate/untitled windows. When placing a second window into a complementary zone via drag or the layout panel, minimum-size conflicts auto-fit both windows by default (or prompt first when **Ask before adjusting minimum size** is enabled).
- **Multi-window arrangement** (`⌃⌥T` → `L`): Assign multiple windows to zones across templates or display groups (`←`/`→` zones, `↑`/`↓` windows, `Space` assign, `Delete` clear, `[`/`]` switch templates, `Return` apply).
- **Return to group** (`⌃⌥R`): Brings your most recent multi-window layout or comparison back to the front together and focuses the main window, skipping closed, minimized, inaccessible, or off-desktop windows and letting you pick a replacement main window under **Group windows**.
- **Optional open-zone suggestions**: Under **Settings → Layouts → Suggestions for open zones** (defaults to **Off**), enable **Icons and titles** or **Window previews** (temporary on-device thumbnails; requires optional Screen Recording access) to populate remaining zones right after placing a window.

### Workspace Profiles, Excluded Apps & Automation

- **Workspace profiles**: In **Settings → Custom → Workspaces** or the menu bar popover, capture up to 24 visible standard windows as a persistent profile keyed by app bundle identifier and display, then restore the layout in one click.
- **Excluded apps**: Pick running or installed apps in **Settings → Layouts → Excluded apps** to skip them during edge snapping, quick layouts, open-zone suggestions, and workspace profiles.
- **`modatile://` URL scheme**: Automate actions from scripts, launchers, or workflows:
  - `modatile://snap/<zone>` (for example `left`, `center-third`, `left-two-thirds`, `top-left`, `fill`, `center`)
  - `modatile://template/<id-or-slug>`
  - `modatile://profile/<id-or-slug>`
  - `modatile://undo`
  - Strict parser rejects oversized URLs (> 256 bytes), unknown commands/zones, control characters, and path traversal tokens.
- **Apple Shortcuts (App Intents)**: Native intents for **Snap Active Window**, **Apply Layout Template**, **Apply Workspace Profile**, and **Undo Last Window Placement**.

## Comparison

Objective comparison of **modaTile** with **Rectangle** and **Magnet** (see the full breakdown on the [Rectangle & Magnet comparison page](https://modainnovation.com/compare/rectangle-alternative)):

| Capability | modaTile | Rectangle | Magnet |
| :--- | :--- | :--- | :--- |
| **Price & License** | Free, open source (Apache 2.0) | Free, open source (MIT); paid Rectangle Pro available separately | Paid one-time purchase on Mac App Store (closed source) |
| **Drag Snapping** | Edge/corner snapping + customizable top layout drop strip | Edge/corner snap areas | Edge/corner snapping + menu bar & green-button hover menu |
| **Keyboard Shortcuts** | 21 customizable shortcuts incl. 1/2 → 2/3 → 1/3 cycling & layout panel (`⌃⌥T`) | Customizable shortcuts incl. repeated-press cycling | Customizable shortcuts for halves, thirds, quarters & custom sizes |
| **Custom Split Layouts** | Built-in visual split-tree editor (percent or fixed pt) + JSON import/export | Fixed presets in free version (custom layouts in paid Rectangle Pro) | Presets + custom window sizes & shortcuts |
| **Window Groups & Workspaces** | Side-by-side compare, multi-window arrange, group recall (`⌃⌥R`), persistent workspace profiles | Single-window tiling in free version (app layouts in paid Rectangle Pro) | Single-window snapping |
| **Multi-Display** | Proportional throw, saved Display Groups, cross-screen spanning canvases | Cross-display throw & independent screen snapping | Up to 6 external displays, portrait/landscape snapping & throw |
| **Automation** | `modatile://` URL scheme + Apple Shortcuts (App Intents) | `rectangle://` URL scheme | Menu bar, drag & shortcuts (iCloud settings sync) |
| **System Requirements** | macOS 15 (Sequoia)+, Apple Silicon (M1+) | macOS 14+ (legacy builds for older macOS), Intel & Apple Silicon | macOS (Ventura / Sonoma / Sequoia+), Intel & Apple Silicon |

Need Intel Mac support or an older macOS version? **Rectangle** (MIT) and **Magnet** both support Intel and pre-Sequoia Macs. Looking for a free, Apache 2.0 native Apple Silicon manager with custom split-tree layouts, multi-display groups, window-group recall, workspace profiles, and Shortcuts/URL automation without a paid upgrade tier? **modaTile** is built for that workflow.

## Requirements & Installation

### Requirements

- **macOS 15 (Sequoia) or later**
- **Apple Silicon** (M1 or newer)

### Standalone Download

1. Download the latest DMG from the [modaTile Download Page](https://modainnovation.com/downloads/modatile) ([direct DMG](https://modainnovation.com/modatile/download)) or [GitHub Releases](https://github.com/ModaInnovation/modatile/releases/latest).
2. Open the `.dmg` and drag **modaTile** to **Applications**.
3. Launch **modaTile** from **Applications** and follow the onboarding prompt to grant window access.

### Install via Moda Hub

Prefer one place to install and update all Moda apps? Download [Moda Hub](https://modainnovation.com/downloads) ([direct DMG](https://modainnovation.com/modahub/download)).

### Permissions & Updates

- **Window access (required)**: Needed to read and move/resize windows across apps. The System Settings pane name depends on your macOS version:
  - **macOS 15 – 26**: **System Settings → Privacy & Security → Accessibility** — enable **modaTile**.
  - **macOS 27.0 – 27.2**: **System Settings → Privacy & Security → Device Control & Data Access** — enable **modaTile**.
  - **macOS 27.3+**: **System Settings → Privacy & Security → System & App Protection Override** — add **modaTile** and choose the apps to allow ([Apple permission documentation](https://support.apple.com/en-us/149699)).
- **Screen Recording (optional)**: Only required if you opt in to **Window previews** thumbnails under **Settings → Layouts → Suggestions for open zones**. Every tiling, template, display-group, and workspace feature works without Screen Recording.
- **Language & Updates**: Bilingual **English** and **简体中文** UI (follows macOS Preferred Languages or switches manually in **Settings → General**). Sparkle checks for signed updates daily by default (**Updates** in the menu bar popover or **Settings → Updates**).

## Build from Source, Privacy & License

### Build from Source

Requires an **Apple Silicon Mac** running macOS 15+ with **Swift 6.0 / Xcode** developer tools installed.

```bash
git clone https://github.com/ModaInnovation/modatile.git
cd modatile

# Run unit tests
bash Tests/run.sh

# Build the release binary
swift build -c release
```

### Privacy & Security

- **100% local, zero telemetry**: modaTile requires no account and sends no analytics (`SUEnableSystemProfiling` is disabled).
- **On-device window data**: Window frames and titles are read locally via macOS Accessibility APIs only when tiling, listing candidates, or checking group members. Optional open-zone thumbnails are captured temporarily in memory via ScreenCaptureKit and never uploaded.
- **Signed update checks**: The only network request is Sparkle update checking with Ed25519 signature verification (`SURequireSignedFeed` and `SUVerifyUpdateBeforeExtraction` enabled), configurable in **Settings → Updates**.

### Contributing & License

Bug reports and pull requests are welcome on [GitHub](https://github.com/ModaInnovation/modatile).

Licensed under the [Apache License 2.0](LICENSE).

## Part of the Moda Innovation Suite

**modaTile** is part of [Moda Innovation](https://modainnovation.com) — a free, open-source suite of native Apple Silicon macOS utilities, installable individually or together via [Moda Hub](https://modainnovation.com/downloads):

| App | What it does | Links |
| :--- | :--- | :--- |
| **modaTile** | Window manager with drag snapping, keyboard shortcuts, custom split layouts, display groups, and workspace profiles | [Website](https://modainnovation.com/modatile) · [GitHub](https://github.com/ModaInnovation/modatile) |
| **modaBar** | Menu bar icon manager with search, notch support, and per-display layouts | [Website](https://modainnovation.com/modabar) · [GitHub](https://github.com/ModaInnovation/modabar) |
| **modaShot** | Native screenshot, scrolling capture, annotation, OCR, GIF, and screen recording tool | [Website](https://modainnovation.com/modashot) · [GitHub](https://github.com/ModaInnovation/modashot) |
| **modaPaste** | Local-first clipboard manager with searchable history, pinned items, and quick paste | [Website](https://modainnovation.com/modapaste) · [GitHub](https://github.com/ModaInnovation/modapaste) |
| **modaNitor** | Mac system monitor that explains why your Mac is slow, won't sleep, or lacks power | [Website](https://modainnovation.com/modanitor) · [GitHub](https://github.com/ModaInnovation/modanitor) |
| **modaClean** | Developer & AI coding disk cleaner, folder size map, and related-file app uninstaller | [Website](https://modainnovation.com/modaclean) · [GitHub](https://github.com/ModaInnovation/modaclean) |

Explore all apps at [modainnovation.com](https://modainnovation.com) or on [GitHub](https://github.com/ModaInnovation).

---

<sub>Other product names are trademarks of their respective owners. Moda Innovation is not affiliated with them.</sub>
