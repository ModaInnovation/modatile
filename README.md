<h1 align="center">
  <img src="Resources/modaTile.png" width="80" alt=""><br>
  modaTile
</h1>

<p align="center">
  <strong>Native window tiling for Mac</strong><br>
  Apple silicon · macOS 15 or later · Free and open source
</p>

<p align="center">
  <a href="https://modainnovation.com/downloads/modatile"><strong>Download for Mac</strong></a> ·
  <a href="https://modainnovation.com/modatile">Try the interactive demo</a> ·
  <a href="https://github.com/ModaInnovation/modatile/actions/workflows/macos.yml">Build history</a> ·
  <a href="README.zh-CN.md" lang="zh-CN">简体中文</a>
</p>

Looking for a free, open-source **Rectangle or Magnet alternative**? See [how modaTile compares with both](https://modainnovation.com/compare/rectangle-alternative). It’s part of Moda, a free and open-source [Setapp alternative](https://github.com/ModaInnovation).

Drag a window by its title bar. A layout strip appears at the top of the display. Move the pointer over a zone to preview the new position, then release the mouse. Try placing your browser in the left two-thirds of the screen. Drag Notes into the remaining third on the right.

<p align="center">
  <img src="Docs/layouts-en.webp" width="560" alt="modaTile showing a window in the left two-thirds of a display and the six available layouts.">
</p>

[Install](#installation) · [Controls](#controls) · [Updates](#updates) · [Build from source](#build-from-source)

## Installation

1. Download the latest DMG from the [website](https://modainnovation.com/downloads/modatile) or [GitHub Releases](https://github.com/ModaInnovation/modatile/releases/latest), open it and drag **modaTile** to **Applications**.
2. Open modaTile from **Applications**. If macOS blocks the first launch, go to **System Settings → Privacy & Security** and choose **Open Anyway** for modaTile.
3. In **Settings → Layouts**, move the pointer over the sample layouts to try them. Press ⌃⌥T in the app you want to arrange. On macOS 27.3 and later, **Allow this app** requests access to that app and opens System Settings. If no prompt appears, add or select modaTile there and choose the app. On earlier versions, choose **Open System Settings**.

The permission appears under **Privacy & Security**. Its name depends on your macOS version.

| macOS | Where to grant access |
| --- | --- |
| 27.3 or later | Open **System & App Protection Overrides** and click **+** to add modaTile. Select the apps you want to arrange or review the option to allow access to all apps. |
| 27.0 to 27.2 | Open **Device Control & Data Access** and enable modaTile. |
| Earlier versions | Open **Accessibility** and enable modaTile. |

Reopen modaTile if prompted. You can find it in the menu bar.

modaTile follows the order of **Preferred Languages** in **System Settings → General → Language & Region**. It uses the first Chinese or English entry it finds. All Chinese variants use Simplified Chinese. If neither language is listed, modaTile uses English.

## Controls

| Action | How to use it |
| --- | --- |
| Place a window | Drag the title bar and release over a zone in the strip at the top of the pointer’s display. In WeChat, the blank left sidebar also starts a drag. Automatic is the default. |
| Move freely | Release outside the zones to leave the window where you dragged it. Press ⌃⌥Z to restore the original position. |
| Choose a layout | Press ⌃⌥T to open the panel on the active window’s display. Use the arrow keys and press Return, or click a zone. |
| Compare two windows | In the layout panel, press Tab or click **Pair with window**. Use ↑ and ↓ to choose a reference window and ← and → to change the split. Press Return to apply. |
| End a comparison | Press ⌃⌥Z or choose **End comparison** in the menu bar. Windows you moved manually stay where you put them. |
| Return to group | Press ⌃⌥R or choose **Return to group** in the menu bar to bring your last group forward and focus the main window. Open **Group windows** to check availability and window titles. |
| Cancel | Press Esc to dismiss the panel. During a drag, release the mouse after Esc to restore the original position. |
| Undo | Press ⌃⌥Z or choose **Undo last placement** in the menu bar. If you moved the window manually afterward, modaTile keeps its new position. |

Choose from 16 positions across **Halves**, **Wide left**, **Wide right**, **Thirds** (first, center and last third), **Stack**, **Quarters** and **Fill**. Stack comes first on portrait displays. Dragging to the left, right or bottom edge snaps to that half, corners snap to quarters and the top edge beside the strip fills the screen. Moving a window to another display scales its position and size proportionally within the target display's usable area. Exit full screen before tiling. For apps with a custom title bar, drag an empty part of the bar or press ⌃⌥T.

A blue dot suggests a complementary zone when the second window has fit that size. For unknown sizes, select a zone to try it. If an app's minimum size would close the gap, modaTile puts the second window back and offers a preview of an adjusted split. Confirm to resize both windows, or press Esc to cancel. If the windows need more width, try stacking them. ⌃⌥Z undoes a confirmed adjustment for both windows.

### Fill open zones

Place a window in a multi-zone layout by dragging it or using the keyboard. Suggestions appear in an open zone, with windows that fit on that display listed first. Scroll for more. A lock marks the first window and occupied zones. Start typing, click elsewhere or press Esc to keep just the first placement.

Click a candidate or press ⌃⌥T again while suggestions are visible to use the keyboard. Use ← and → to choose a zone, ↑ and ↓ to choose a window, Space to assign it and Delete to clear it. For duplicate or missing titles, click the original window to confirm. You can leave zones empty. Click **Apply layout** or press Return after assigning windows to move them. Tab opens **Arrange windows** with your selections. A single ⌃⌥Z restores the whole group, including the first window's original position. Windows you adjusted manually keep their new positions.

**Settings → Layouts → Suggestions for open zones** defaults to **Icons and titles**. Choose **Off** to dismiss automatic suggestions or **Window previews** for temporary, on-device thumbnails. Thumbnails require Screen Recording access. Until you grant access, the picker uses icons and titles.

### Return to a window group

Compare two windows or apply a layout to several windows. After replying to a message, press ⌃⌥R to bring those specific windows forward at their current sizes and positions. You can change the shortcut in **Settings → Shortcuts**.

After dropping a window into a layout with several zones in the top strip, choose **Continue arranging…** from the menu bar. The window starts in the zone you chose. In a new multi-display layout, the main window starts on its current display when that display has a single independent zone.

modaTile reports how many windows returned and why others were skipped. It skips closed, minimized, inaccessible and off-desktop windows. If the main window is unavailable, choose a replacement from **Group windows** to return with that window focused. You can also focus a member and choose **Set as main window**. Placing or undoing an unrelated single window keeps the group available. A successful group undo, ending the comparison or quitting modaTile clears it. The most recent group lives in memory for this session.

### Custom layouts

<p align="center">
  <img src="Docs/custom-en.webp" width="560" alt="The Development template with a 70% left pane and a right column split into 40% and 60% zones.">
</p>

In **Settings → Custom**, select a zone to split it horizontally or vertically. Drag a divider or enter a percentage or a fixed size in points for either side. Swap the two sides or merge a whole branch. Changes are saved on this Mac. Use the Export and Import buttons in the template toolbar to share versioned JSON files; imports validate coordinates and partition rules and rename duplicates instead of overwriting built-in or existing layouts. The Development template gives the left window 70% of the usable width and divides the remaining column 40% above and 60% below, after spacing.

In **Settings → Layouts → Choose layouts…**, select the presets, saved templates and display groups you want in the top strip. Each group shows its zones on the current display when its screens are connected. Changes are saved automatically. **Clear** hides the strip, and **Restore defaults** brings back the presets and the current layout. ⌃⌥T still opens the full panel.

Drag a window to a zone in the top strip to place it. For several windows, press ⌃⌥T, then L, or click **Arrange windows**. Choose a zone, then a window. Use ← → for zones, ↑ ↓ and Space to assign a window, Delete to clear a zone, and [ or ] for templates. Return applies the preview. Esc cancels. Unassigned zones stay empty. If a window exceeds its zone, modaTile attempts to roll back the group. ⌃⌥Z restores the latest group, skipping windows you moved manually.

### Display groups

<p align="center">
  <img src="Docs/groups-en.webp" width="560" alt="Example Office group with a MacBook Pro and two stacked external displays, each using a different layout.">
</p>

In **Settings → Custom → Display groups**, check the displays you want, label them, and choose a template or Fill for each. Save the group. For a folding display with two extended screens, use the numbered map to identify the upper and lower panels. A pair of matching models follows the relative order in macOS when reconnected in the same orientation. Review the map after changing the arrangement. A missing screen or deleted template makes the affected group unavailable until you reconnect or edit it.

Press ⌃⌥T, then L. Choose a group from the menu, or use **All displays** with the active template or **One per display**. Pick a zone and choose **Move current** to send one window there. To place a group, assign windows from the visible desktops and choose **Apply layout**. ⌃⌥Z restores eligible windows to their original screens. Groups store screen and layout choices. Choose the actual windows each time.

When an external display is unplugged or wakes, the current layout panel closes and modaTile refreshes the connected displays. Group undo restores windows on displays that remain available and keeps windows from the missing display in the undo record. After reconnecting the display, press ⌃⌥Z again to continue when those windows are still at their placed positions.

Each display normally gets its own zones. To deliberately span adjacent screens, mark both as **Span** and choose a canvas template. This requires a continuous horizontal or vertical strip of usable screen space and macOS “Displays have separate Spaces” turned off. Independent layouts work with either setting.

### Workspace profiles & excluded apps

In **Settings → Custom → Workspaces**, capture your currently visible standard windows as a persistent profile keyed by app bundle identifier and display. Apply saved profiles or templates from the menu bar popover, and capture a new profile in one click.

In **Settings → Layouts → Excluded apps**, add apps by bundle identifier or from the running-apps menu. Excluded apps are skipped by edge snapping, quick layouts, multi-window suggestions and workspace profiles.

### URL scheme & Shortcuts

Automate modaTile with the `modatile://` URL scheme: `modatile://snap/<zone>` (for example `left`, `center-third` or `left-two-thirds`), `modatile://template/<id-or-slug>`, `modatile://profile/<id-or-slug>` and `modatile://undo`. Invalid commands, unknown zones, path traversal tokens and oversized URLs are rejected.

The same actions are available in Apple Shortcuts via App Intents (**Snap Active Window**, **Apply Layout Template**, **Apply Workspace Profile** and **Undo Last Window Placement**).

### Compare two windows

Start in the window you want to type in. The picker lists eligible windows on the same display and desktop, including separate documents in one app. Hover over a row to outline the original window. For matching or missing titles, choose **Identify…** and click the original window. The blue preview is your main window and teal is the reference. Press Tab to return to single-window layouts or Esc to cancel.

After confirmation, modaTile checks the actual sizes, tries one correction if needed and returns focus to the main window. A change of orientation asks for confirmation. The latest placement replaces the previous undo record. Undo skips closed, unavailable or manually adjusted windows.

In **Settings → Layouts**, choose Automatic, require Shift, Control or Command during a drag, or turn the strip off. You can also adjust window spacing from 0 to 32 points, set global shortcuts or launch at login. modaTile uses macOS Accessibility to read and set window positions and sizes. It reads window titles locally when showing suggestions, listing windows or checking group members. All layout actions work with icons and titles.

## Updates

Sparkle checks for updates daily by default. Choose **Check for Updates…** in the menu bar or **Check for updates** in **Settings → Updates**. When an update is available, choose **Install and relaunch**. Sparkle verifies the signature before installation.

## Build from source

modaTile uses Swift, AppKit, SwiftUI and Sparkle 2.11.0. Use an Apple silicon Mac with Xcode 26.3 or newer and the macOS 26 SDK or later.

```bash
git clone https://github.com/ModaInnovation/modatile.git
cd modatile
bash Tests/run.sh
./setup-signing.sh
./build.sh
```

The build and test scripts download Sparkle on first use and verify its SHA-256 checksum. Run `./setup-signing.sh` once to create a local signing identity. For subsequent builds, run `./build.sh`. The signing files go to `~/agent-output/secrets/modaTile/build` and the app and DMG go to `~/agent-output/apps/modaTile`. Override these paths with `MODATILE_SIGNING_DIR` and `MODATILE_OUTPUT_DIR`.

<details>
<summary>Signing and release workflow for maintainers</summary>

The [macOS workflow](.github/workflows/macos.yml) runs tests and compiles the app in parallel on branch pushes and pull requests. It uses temporary signing keys to verify the DMG, first release, upgrades, feed integrity and rollback protection. Successful pushes to `main` retain the unsigned executable for seven days. You can also run the workflow manually to rehearse packaging.

Push an increasing `vMAJOR.MINOR.PATCH` tag on a commit that passed CI on `main`. The release job checks the repository, commit and SHA-256 digest before reusing the artifact. It reruns tests and compilation if needed. The first release takes its version from `Resources/Info.plist`. Later releases use the tag and increment the build number from the previous signed `appcast.xml`. The workflow signs the app, uses a separate Ed25519 key to sign the DMG and feed, and verifies both checksums on the GitHub draft before publication.

The `macos-release` environment is restricted to release tags and uses `MODATILE_KEYCHAIN_BASE64`, `MODATILE_KEYCHAIN_PASSWORD` and `SPARKLE_PRIVATE_KEY`. Independent distributions need their own repository ID, bundle identifier, certificate fingerprint, Sparkle public key, feed URL and matching release tests.

</details>

## License

[Apache License 2.0](LICENSE)

Other product names are trademarks of their owners. Moda Innovation isn’t affiliated with them.
