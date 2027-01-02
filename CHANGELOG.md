# Changelog

Windowry follows [Semantic Versioning](https://semver.org/). This changelog uses the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format.

## Unreleased

## 1.1.0 — 2027-01-02

### Interface improvements

- Strengthen secondary text contrast across Settings and setup.
- Show application names in window rules and confirm removal by app and action.
- Match setup and Switcher instructions to the chosen shortcuts and sticky mode. Hide horizontal controls in vertical search.
- Highlight layout positions with keyboard focus and show app and warning counts above the list before applying.

### Added

- Preview Layout Recipes before applying and undo the most recent layout moves.
- Retry reconnect placement without clearing saved positions until verified.
- Test an application rule against an open window without moving it.
- Show a per-display layout diagram and highlight windows from the list.
- Add an optional Buy Me a Coffee link in About and the README.

### Changed

- Size switcher cards automatically, retain manual sizing and enlarge the app icons.
- Show Snap Suggestions and Dock thumbnails individually as captures finish.
- Batch Accessibility reads and refresh the affected apps after window notifications.
- Confirm Accessibility resets and explain permissions failures.
- Remove the unused tab overlay and separate Dock geometry and CLI command handlers.

### Fixed

- Open Layouts directly from **Manage Layouts…** and report busy operations accurately.
- Use the same constrained sizes for layout previews and placement. Preserve retryable undo moves and report planned CLI counts.
- Keep edge snaps on the preview display, check delayed size changes in eighths and retry reconnect recovery after dragging.
- Correct vertical navigation in incomplete switcher rows and skip ambiguous thumbnail matches.

## 1.0.0 — Initial public release

Windowry requires macOS 26 Tahoe or later and runs natively on Apple silicon and Intel.

### Added

- Snap Assist with 28 window arrangements, keyboard shortcuts and live previews while dragging.
- Snap Suggestions lets you choose a window for the next open space with the pointer or keyboard. The panel respects your outer margin and can include minimized windows and windows from other displays.
- Auto Flow for automatic tiling on each display, directional navigation, and resizing.
- Window Switcher with keyboard navigation, fuzzy search, Pinyin matching and optional live thumbnails.
- Dock Preview with window controls, configurable click behaviour and individual thumbnail updates. Dock previews scroll when space is limited.
- Liquid Glass in the Settings sidebar, Snap Suggestions, Window Switcher and Dock Preview. Reduce Transparency and Increase Contrast switch these surfaces to solid backgrounds.
- Layout Recipes to save, preview and restore window arrangements, with optional launching of missing apps.
- Custom shortcuts, app and window exclusions, launch at login and a local command-line interface.
- A setup guide and permission checks for Accessibility and optional Screen Recording. About includes version details, release checks and project links.
- Universal macOS builds for Apple silicon and Intel, signed with the persistent nomorebits certificate and distributed with SHA-256 checksums.
- Eight snap positions in a 4 × 2 picker, with assignable shortcuts and a warning when a window cannot fit.
- Window spacing presets and a live spacing diagram in Settings.
- Display profiles, previous and next display shortcuts, a display destination menu and session-based reconnection recovery in Snap Assist.
- Independent switcher modifiers, sticky selection, adjustable preview sizing and Dock delays, middle-click actions and optional desktop previews.
- First-match app and title rules, settings import and export, filtered window lists, workspace events and CLI commands for inspection, sizing and display transfers.
- Set minimum window dimensions and choose whether floating windows should stay inside the display or outer margin.
- Move and resize floating windows with optional modifier drags. Snap Assist can also center newly opened windows.
- Choose Snap Suggestions in the setup guide and optionally grant Screen Recording for all three preview features.
- Reset Windowry’s Screen Recording permission from Settings → General when macOS shows access is on but previews remain unavailable.

### Fixed

- Apply eighth-slot fit checks to window rules and show unavailable slots in the picker.
- Keep edge previews aligned with the target frame when moving between displays.
- Track the Dock Preview card under the pointer so desktop-sized peeks switch between windows reliably. Reuse recent captures while the panel is open.
- Auto Flow follows main-window changes and observes window closure directly. Retry transient window notification registration failures after app launch.
- Apply the inner gap consistently to snap presets and Snap Suggestions.
- Reduce redundant preview window updates and calculate Auto Flow display ownership once per window.
- Check actual window sizes after snapping, arranging columns and tiling. Move constrained windows back into view and avoid repeated Auto Flow writes when an app rejects its assigned size.
- Layout recipes verify actual window sizes and move constrained windows back inside the display, preserving outer margins where possible.
- Layout recipes with **Open missing apps** enabled now request a window from apps still running in the background. Successful restores no longer show an alert.

### Changed

- Refine the Liquid Glass preview panels, increase Dock card definition and give edge-snap targets a two-tone outline.
- The setup guide now asks whether to start Windowry at login in a separate final step.
