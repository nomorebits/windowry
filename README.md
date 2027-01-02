<div align="center">

  <img src="Branding/AppIcon/Windowry-Icon-Light-1024.png" width="112" alt="Windowry app icon" />

  <h1>Windowry</h1>

  <p><b>A powerful, local-first window manager for macOS.</b></p>

  <p>
    Snap, tile, switch and save window layouts from the menu bar.<br/>
    Free and open source under GPL-3.0-or-later.
  </p>

  <p>
    <a href="https://github.com/nomorebits/windowry/releases"><img src="https://img.shields.io/badge/source-1.1.0-blue" alt="Windowry source version 1.1.0" /></a>
    <a href="https://github.com/nomorebits/windowry/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/nomorebits/windowry/ci.yml?branch=main&label=CI" alt="CI status" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue" alt="License: GPL-3.0-or-later" /></a>
    <img src="https://img.shields.io/badge/macOS-26%2B-3b3560" alt="macOS 26 or later" />
  </p>

  <p>
    <a href="https://nomorebits.github.io/windowry-site/">Website</a>
    &nbsp;·&nbsp;
    <a href="#download"><b>Download</b></a>
    &nbsp;·&nbsp;
    <a href="#installation">Install</a>
    &nbsp;·&nbsp;
    <a href="#features">Features</a>
    &nbsp;·&nbsp;
    <a href="#privacy">Privacy</a>
    &nbsp;·&nbsp;
    <a href="#development">Development</a>
    &nbsp;·&nbsp;
    <a href="#support-windowry">Support</a>
  </p>

</div>

<div align="center">

  <img src="Branding/README/Windowry-Banner.png" width="100%" alt="Windowry — More than window snapping. Snap Assist places an editor on the left. Snap Suggestions shows four windows for the right half, with Inbox highlighted." />

</div>

Windowry lives in the menu bar and stays out of your way. Snap a window to one side, then choose another from Snap Suggestions to fill the other side. You can also let Auto Flow tile your workspace, switch windows by sight, and save layouts as local files.

Native Swift, universal for Apple silicon and Intel, local-first, with no accounts and no telemetry. Current builds link no networking frameworks.

## Installation

Windowry needs **macOS 26 Tahoe or later** on Apple silicon or a [compatible Intel Mac](https://support.apple.com/en-us/122867). The Settings sidebar, Snap Suggestions, Window Switcher and Dock previews use native Liquid Glass. Turn on Reduce Transparency or Increase Contrast in System Settings → Accessibility → Display for solid backgrounds.

### Download

Find signed downloads for Apple silicon and Intel and their SHA-256 checksums on [GitHub Releases](https://github.com/nomorebits/windowry/releases). This README describes the 1.1.0 source tree. If the latest download is older, [build from source](#build-from-source) to try the new features.

1. Download either the DMG or the ZIP and [verify the checksum](#signing-and-verification).
2. Open the DMG or extract the ZIP. Move **Windowry.app** to Applications and open it from there.
3. Grant **Accessibility** when the setup guide asks.
4. Choose your window arrangement and features. On **Switching and previews**, select **Request Screen Recording…** for live thumbnails or **Continue** to skip this permission.
5. Choose whether to **Start Windowry at login**, then select **Finish Setup**.

**Accessibility is required** to read window geometry and move or focus windows when asked. **Screen Recording is optional**, used only for live window thumbnails in Snap Suggestions, Window Switcher and Dock Preview; without it, cards show app icons instead.

### Signing and verification

Official downloads use the persistent, self-signed **nomorebits Windowry Release** certificate. Apple has not notarized Windowry. Gatekeeper may warn you on first launch. Only proceed if you trust the source and have verified the download. Never disable Gatekeeper or install a certificate to run Windowry. You can also build from source below.

Run `shasum -a 256` on the downloaded ZIP or DMG and compare the result with the matching entry in `Windowry-<version>-SHA256.txt`. Discard a mismatched download. After extracting the app, verify it from a trusted checkout of this repository, substituting the path to your copy.

```sh
./Scripts/verify-signing.sh /Applications/Windowry.app
```

The script checks the app and bundled CLI on both architectures against [the public certificate](App/WindowryRelease.crt). Its SHA-256 fingerprint is `270cc13c3cdae9f4c44af839a911931005134b3f23f0c7dc9047f2278218aa46`. A matching certificate establishes continuity with that signing key. Apple has not verified the publisher.

If macOS blocks a verified download you trust, use **System Settings → Privacy & Security → Open Anyway** after trying to open it.

### Updating

Quit Windowry from the menu bar, replace **Windowry.app** in Applications and reopen it from there.

**Switching from a local build?** When the signing identity changes, macOS may ask you to grant Accessibility and optional Screen Recording again. If a switch is already on, [check the running copy](#if-a-permission-looks-enabled-but-does-not-work) before changing any permissions.

Keeping the same certificate and bundle ID helps macOS recognize updates. macOS may still request confirmation.

### Build from source

Building requires Swift 6.2 or later and the macOS 26 SDK or later. The Xcode 26 Command Line Tools are sufficient.

```sh
git clone https://github.com/nomorebits/windowry.git
cd windowry
./Scripts/build-app.sh release    # universal arm64 + x86_64 → build/Windowry.app
open build/Windowry.app
```

To keep Accessibility permission stable across rebuilds, create the optional local signing identity once:

```sh
./Scripts/create-dev-identity.sh
./Scripts/build-app.sh release
```

Without a local identity, builds use ad-hoc signing and may require new grants after a rebuild. Local and public release identities are separate.

### Uninstall

Turn off **Launch Windowry at login**, quit Windowry and move `Windowry.app` to the Trash. To remove local data as well:

```sh
rm -rf ~/Library/Application\ Support/Windowry
defaults delete io.github.nomorebits.windowry
```

If you removed the app without turning off **Launch at login**, also delete `~/Library/LaunchAgents/io.github.nomorebits.windowry.plist`.

## First steps

- Open the Windowry menu bar icon to find Settings or reopen the Setup Guide. Under **General**, check Accessibility if windows do not move.
- Try **Snap Assist** with `⌃⌥←` and `⌃⌥→`. Use **Windows → Off** to pause drag snapping, tiling and built-in arrangement shortcuts. Manual commands, layout shortcuts, the switcher and Dock Preview remain available.
- To keep the macOS app switcher, turn off **Enable Windowry switcher** in **Settings → Switcher**. By default, release Command to switch in the grid or type a search and press Return in the vertical list. Escape cancels.
- **Settings → Shortcuts** lets you rebind or disable shortcuts. Auto Flow reserves its own commands only while active. In particular, change `⇧⌘T` or `⇧⌘R` if you use them in your browser.

### If a permission looks enabled but does not work

Windowry checks both permissions when you open its menu and follows changes while you grant access in System Settings. **Settings → General → Reveal Running App** shows the exact copy macOS needs to authorize. The bundled CLI also reports both permissions with `windowry status`.

For Screen Recording, click **Check Access…** under **Settings → General** to ask ScreenCaptureKit directly. This can show a macOS permission prompt. The check lists available capture sources without taking screenshots.

If access remains unavailable, quit Windowry from the menu bar and reopen the same copy from Applications. If macOS shows access is on but Windowry still reports it unavailable, choose **Reset Permission…** under the affected permission in **Settings → General**. Confirm the reset, approve the new request and choose **Quit & Reopen** if prompted. Each reset affects only the selected permission for Windowry.

Screen Recording is optional. For local development, use the stable signing identity described above.

## Features

- **Snap Assist** — 28 presets including halves, quarters, thirds, sixths, eighths and Fill. Drag a window to a screen edge, corner or the menu bar for a live preview and automatic snap when released.
- **Window Positioning** — move or resize a floating window from anywhere inside it with a modifier key combination. Set minimum dimensions, control display boundaries and optionally center new windows.
- **Snap Suggestions** — after snapping a window, click a preview to fill the next open space or use the arrow keys and press Return. Press Escape to dismiss. Configure suggestions in **Settings → Windows → Spacing & Snapping**.
- **Auto Flow** — automatic per-display tiling that reflows as windows open, close or minimize. Move with `⌃⌥⌘` arrows and focus with `⌃⌥` arrows, toggle floating with `⇧⌘T`, switch split orientation with `⇧⌘Space`, balance with `⇧⌘R`, rotate or flip.
- **Window Switcher** — `⌘Tab` shows eligible windows, ``⌘` `` shows the current app’s windows. The thumbnail grid adapts to window count and available width. For a fixed width (120–280 pt), disable **Size horizontal previews automatically** in **Settings → Switcher**. Alternatively, use the searchable vertical list with fuzzy and Pinyin matching; `⌘W/M/H/Q` close, minimize, hide or quit the selection.
- **Dock Preview** — hover a Dock icon to preview its windows. Click to focus, or use a card to minimize, close, maximize, full-screen, hide or quit. Works with bottom, side and auto-hidden Docks.
- **Multiple displays** — move the focused window with `⌃⌥[` and `⌃⌥]` or choose **Move to Display**. Override gaps, margins and automatic tiling per display.
- **New window rules** — match an app and optional title pattern to position, size, float, tile or move newly opened windows.
- **Custom Shortcuts** — rebind all built-in commands in Settings, with conflict warnings, disable/reset and immediate effect. Saved layouts can get their own shortcuts too.
- **Layout Recipes** — capture the current window arrangement as readable JSON under `~/Library/Application Support/Windowry/Layouts`. In **Settings → Layouts**, choose **Preview…** to see a diagram for each display with matched windows, missing placements and apps that would open before applying. Point to a window or use Tab and Shift-Tab to highlight its position. Counts for apps to open and warnings stay above the scrolling list. When an app needs to open, the default button reads **Open Apps and Apply**. **Undo Last Layout** restores the preceding window positions when available in the same arrangement mode. Apps opened by a recipe stay open. Terminal users can also preview with `windowry layout apply <name> --dry-run`. With **Open missing apps** enabled, Windowry also asks running apps without windows to reopen. Some apps require you to open a document manually.
- **Exclusions** — ignore helper windows by app or title regex across Auto Flow, snapping, recipes and optionally Window Switcher and Dock Preview.
- **Launch at login and built-in tiling** — start quietly at login, and switch off macOS’s competing drag tiling from Settings.
- **Local CLI** — bundled at `Windowry.app/Contents/CLI/windowry`; talks to the running app over a local Unix socket, with optional `--json` output:

```sh
CLI=/Applications/Windowry.app/Contents/CLI/windowry
$CLI status
$CLI state --json
$CLI windows --app Finder
$CLI displays --json
$CLI snap leftHalf
$CLI mode flow
$CLI layout save "Work" --launch-missing
$CLI layout apply "Work" --dry-run
$CLI --help
```

Windowry runs as a menu-bar app — it has no Dock icon. Its menu-bar glyph is a custom triple-pane template that adapts to light and dark menu bars.

## Privacy

- **Local-first.** Windowry works entirely on your Mac. Current builds of the app and CLI contain no network code and do not link `Network`, `CFNetwork` or `WebKit`. No telemetry, analytics, crash uploads, accounts or remote config.
- **Opt-in if online features ever arrive.** Any future network feature will be explicit opt-in, user-initiated and documented in [PRIVACY.md](PRIVACY.md); core window management will keep working offline.
- **Local data only.** Preferences live in `UserDefaults`; layouts are JSON files you own; logs use local `OSLog`.
- **Updates open your browser.** *Settings → About → Check for Releases…* opens the GitHub Releases page. Current builds do not check for updates in the background.
- **Permissions.** Accessibility is required; Screen Recording is optional and thumbnails remain in memory only.

Read [PRIVACY.md](PRIVACY.md) for the full statement.

You can check the app’s direct framework dependencies:

```sh
otool -arch all -L /Applications/Windowry.app/Contents/MacOS/Windowry | grep -E 'Network|CFNetwork|WebKit'   # no output
```

Choose **Snap Window → Eighths…** from the menu bar for a four-column, two-row picker. Assign any of the eight positions under **Settings → Shortcuts → Snap Assist**. They start unassigned. For shortcuts using F1–F12, hold Fn or Globe too if your keyboard’s top row controls media or system features. Hold Option while dragging a window near the top or bottom edge to preview the eighth under the pointer, then release the mouse while holding Option. The CLI accepts `topEighth1` through `topEighth4` and `bottomEighth1` through `bottomEighth4`, numbered left to right.

Windowry warns when an eighth is smaller than your configured minimum or when an app refuses to fit. If the app only reports its limit after the resize attempt, Windowry checks the resulting frame and requests the original frame back.

Snap presets and Auto Flow both respect the configured inner gap and outer margin. Set either value to zero for flush edges.

### Window positioning

Open **Settings → Windows → Window Positioning** with Snap Assist or Auto Flow enabled. The mouse modifier and automatic centering are off by default. These tools use Accessibility and work without Screen Recording.

- **Mouse modifier** — choose Control + Option, Control + Shift or Command + Option. Hold the chosen keys before pressing the mouse button. Left-drag anywhere inside a floating window to move it. Right-drag to resize from the corner nearest the starting point. Release the button to finish. Choose **Off** to return those gestures to other apps.
- **Floating window boundaries** — choose **Move freely** (default), **Keep onscreen** to stay inside the usable desktop, or **Respect outer margin** to leave the configured inset. For an ordinary title-bar drag the boundary applies on release. A snap takes precedence.
- **Center newly opened windows** — in Snap Assist, center new standard windows on their own display. Enabling this leaves existing windows in place. Exclusions still apply. Auto Flow places its own tiles.
- **Minimum width and height** — Windowry starts at 200 × 140 points. Use the steppers or **Reset Minimum Sizes** to adjust these limits for Windowry-managed resizing. Native resizing by the app keeps its own limits.

Snapping, Snap Suggestions, column arrangements, Auto Flow and layout restores account for the size each app accepts. When the app requires a larger window, Windowry shifts it inward, relaxing the margin if necessary. A window larger than the usable display may still extend past an edge. Its top-left corner stays reachable when the app allows repositioning. Neighbouring windows keep their sizes, so a constrained window can overlap one of them.

### Workspace controls

- **Windows → Displays** stores settings per connected display. Snap Assist remembers open window positions during a disconnect and attempts to restore them when that display returns during the same session. Windowry makes up to three attempts on reconnect and retains unresolved positions for a later reconnect. Auto Flow recalculates its tiling. Apps can refuse a requested size or location.
- **Windows → New window rules** applies the first enabled match after exclusions. Use an app bundle ID and an optional case-insensitive title regex. Saved rules show the installed app’s name when available. Hover over the name for its bundle ID. Choose **Remove…** and confirm to delete a rule, or press Escape to keep it. Choose an open window and use **Test on This Window** to check whether the draft matches, which rule takes priority, and what target is feasible without moving the window. Float and Tile apply in Auto Flow. A positive minimum can raise the global minimum for manual placements.
- **Switcher** lets you choose Command, Control or Option independently for Tab and grave accent. Instructions follow the selected keys and switching style. In Horizontal mode, adjust the grid width or keep the grid open until Return, click or Escape. Vertical mode hides these options and preserves their values. **Dock** lets you adjust both hover delays. Each has separate middle-click actions and optional desktop-sized previews. Previews use one snapshot after a short pause and require Screen Recording.
- **General → Transfer settings** saves a JSON file containing preferences, profiles, rules, exclusions and shortcuts. Review private patterns and display identifiers before sharing. Import replaces those settings. Back up recipes separately. Login and macOS permissions are unchanged.

For automation, use `windowry inspect [id]`, `center [id]`, `resize WIDTH HEIGHT [id]` or `send DISPLAY_ID [id]`. Omit the window ID to target the focused window. Resize centers the result. Use `windows` and `displays` to look up IDs. The `watch` command prints coalesced local change notifications until interrupted. Query `state --json` for a summary.

### Checking a layout before applying

In **Settings → Layouts**, choose **Preview…** and point to a row to highlight its window, even when windows overlap. The diagram shows current matches. Sizes include Windowry’s minimums. Apps can impose additional limits after a move. Missing apps appear separately. Windowry checks again when applying because available windows and displays can change.

**Undo Last Layout** remembers one set of positions during this session. If only some windows return, restore any minimized windows or reconnect their display and retry. The retry targets unresolved windows that are still open. Undo leaves newly opened apps running.

The CLI reports planned moves in a dry run. In JSON, `planned` counts matched placements and `moved` counts verified moves, which is zero during a dry run.

### Troubleshooting placement and previews

- **A window outgrows an eighth.** Windowry checks the accepted size again after a short delay and attempts to restore the previous frame when the app expands beyond the slot. Try a quarter or a half.
- **A display reconnects during a drag.** Release the window to let Snap Assist retry restoration. Keep the same apps open. Auto Flow recalculates tiles using the destination display’s spacing.
- **One preview is missing.** Two similar windows may be indistinguishable to macOS. Move one or give it a distinct title and reopen the picker. Windowry skips uncertain matches. If all thumbnails are missing, check Screen Recording in **Settings → General**.

### Backing up layouts

Copy the Layouts folder before editing files manually. Windowry uses the name inside each file, so renaming a layout in Settings keeps its file path stable. Each recipe needs a unique ID and name. Settings → Layouts lists files skipped during loading. Check for private window titles and the `launchMissingApps` option before sharing or applying a recipe.

## Development

```sh
./Scripts/test.sh            # Swift Testing suites
./Scripts/verify-release.sh  # tests, lint, universal build, signature and linkage audit
```

The build uses Swift Package Manager and works with only the Xcode Command Line Tools. `swiftlint` and `swiftformat` are optional locally and installed in CI.

| Path | Contents |
| --- | --- |
| `Sources/WindowryKit/` | Pure engines: snap geometry, BSP layout tree, search, shortcuts, exclusions, layout recipes |
| `Sources/WindowryMac/` | AppKit/Accessibility layer: window registry, coordinator, overlays, hotkeys, Dock Preview, recipe storage, login item |
| `Sources/WindowryApp/` | Menu-bar app: `AppDelegate`, setup guide and Settings |
| `Sources/WindowryCLI/` | Local `windowry` CLI client |
| `Tests/WindowryKitTests/` | Swift Testing suites |
| `Branding/AppIcon/` | Cascade icon family, iconset, `.icns`, menu-bar glyph |
| `Scripts/` | Build, test, signing, version bump, verification, packaging |
| [Docs/Design.md](Docs/Design.md) | macOS interface specification and accessibility checklist |
| `Docs/Releasing.md` | Maintainer release checklist |

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup expectations and contribution guidelines. Security issues should be reported privately via [SECURITY.md](SECURITY.md). Our community standards are in [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) and notable changes are listed in [CHANGELOG.md](CHANGELOG.md).

## Support Windowry

Windowry is free and open source. If it makes your day a little easier, you can support its development with a one-time tip.

<a href="https://buymeacoffee.com/nomorebits"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" width="178" alt="Buy nomorebits a coffee" /></a>

## License

Windowry is free software licensed under the **GNU General Public License v3.0 or later** — see [LICENSE](LICENSE). It comes with no warranty. Third-party notices: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Name and icon policy: [TRADEMARK.md](TRADEMARK.md).
