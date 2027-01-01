# Privacy

**Windowry is offline by default. Current builds work entirely on your Mac and have no accounts, no telemetry, no analytics, no crash uploads, no remote configuration and no network code.**

## What Windowry accesses

- **Accessibility:** required to discover other apps’ standard windows and to move, resize, focus, minimize or close them at your request. Used locally through macOS Accessibility APIs.
- **Screen Recording (optional):** When you choose **Settings → General → Check Access…**, Windowry asks ScreenCaptureKit to list available capture sources. This can trigger a macOS permission prompt. The check takes no screenshots and records no audio. With permission, Windowry uses ScreenCaptureKit to create thumbnails for Snap Suggestions, Window Switcher, and Dock Preview. Optional desktop-sized previews capture one larger image after a pause. Snap Suggestions requests thumbnails for the visible page and clears its cache when dismissed. Thumbnails are cached in RAM only, never saved or uploaded. Without it, Windowry falls back to app icons and remains fully functional.
- **Dock:** reads Dock icon geometry through Accessibility so Dock Preview can position itself; never reads Dock contents beyond running app icons.
- **System events:** keyboard/mouse event taps are used while Windowry is running for global shortcuts, the Window Switcher, optional Dock click-to-minimize and optional modifier dragging. When a mouse modifier is enabled, Windowry checks the modifier flags and pointer location to move or resize the window under the pointer. Events are handled locally in memory and never logged with content.

## What is stored locally

| Data | Location |
|---|---|
| Preferences (mode, gaps, shortcuts, exclusions, app rules, display identifiers and profiles, appearance choices, onboarding flag) | `UserDefaults` domain `io.github.nomorebits.windowry` |
| Layout recipes (JSON with app identifiers, display names, window titles, positions and launch preferences) | `~/Library/Application Support/Windowry/Layouts/` |
| Runtime socket and single-instance lock | `~/Library/Application Support/Windowry/` |
| Launch at login (only if enabled) | `~/Library/LaunchAgents/io.github.nomorebits.windowry.plist` |
| Diagnostic logs (local only, system-managed) | macOS `OSLog` |

In current builds, no data leaves your Mac. Layouts and preferences are not synced to any service.

Settings exports are plain JSON at a location you choose. They may contain display identifiers, app identifiers and private title patterns. Window positions for reconnect recovery stay in memory. The CLI watch command listens for a local macOS notification indicating workspace activity. Other local listeners can observe its timing. The notification contains no window titles, app names or images.

## Future online features

Windowry may add optional online features later (for example sharing, sync or an in-app updater), but only under these rules:

- They are **off by default** and require explicit opt-in and a user action; nothing is uploaded or fetched silently in the background.
- The data sent, the endpoints contacted and how to turn the feature off are documented here before release.
- Core window management and local recipes stay fully functional without them.
- Current and past builds have no network code; this policy will be updated before any online feature ships.

## Updates and external links

Current builds of Windowry do not contact a server to check for updates and make no background network requests.

- **Check for Releases…** (Settings → About and the menu bar) opens the GitHub Releases page in your default browser. Your browser’s own privacy policy applies from that point.
- The **Project on GitHub**, **Report an Issue** and **Privacy Policy** links in Settings → About open GitHub in your browser when clicked.
- **Buy Me a Coffee** in Settings → About opens the nomorebits page in your browser when clicked. Windowry never receives your payment details.
- Any future online or self-updating feature will be opt-in and will be disclosed here and in the changelog before release.

## Removing your data

Quit Windowry and delete the paths above; see the Uninstall section in [README.md](README.md).
