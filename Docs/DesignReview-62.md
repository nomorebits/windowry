# Windowry 1.1.0 build 62 design review

**Recommendation** — Keep the current visual direction. Prioritise rule recovery and accurate keyboard instructions. The main usability risk is a mismatch between what a control promises and what happens after a click or key release.

## Scope and evidence

Reviewed the working tree for build 62 against the [Apple HIG references and review procedure](Design.md#design-review-process). Rendered the real SwiftUI views offscreen with isolated preferences. Inspected 42 Settings states across seven panes, light and dark appearances and 780 × 540, 880 × 640 and 1150 × 720 pt. Inspected all four 640 × 540 setup steps in both appearances. These 50 images show initial viewports with fixture data. The harness used a placeholder app icon and did not reproduce live backdrop blending, active window focus, scrolling or every saved state.

Reviewed the menu, dialogs, rules, layouts, keyboard event handling, Auto Flow controls and floating panels in source. The observations below are review findings, not completed interaction tests. The release maintainer owns outstanding checks until assigned in a PR.

## Findings in priority order

| Priority | Evidence and user impact | Change and acceptance test |
| --- | --- | --- |
| High | [Rules](../Sources/WindowryApp/Views/WorkspaceSettings.swift#L55) immediately removes a configured rule. A mistaken click loses its conditions, action and priority without an in-place recovery path. | Offer Undo that restores the same rule and position, or confirm removal by app name. Remove the middle of three rules, recover it and verify precedence and enabled state after relaunch. |
| High | [Switcher instructions](../Sources/WindowryMac/Preferences.swift#L30) always describe Command and release to switch. [The event tap](../Sources/WindowryMac/SwitcherEventTap.swift#L245) honours configured modifiers and keeps sticky mode open. [Setup](../Sources/WindowryApp/Views/OnboardingView.swift#L205) repeats the defaults. Users can follow the visible directions and get the wrong result. | Derive setup, style summary and help from the same preferences. Test different modifiers for all windows and current app, sticky on and off, and vertical search. Keep the overlay free of instructions. |
| Medium | [Layout preview](../Sources/WindowryApp/Views/LayoutPreviewSheet.swift#L33) links the diagram to text only on hover. The text preserves the geometry, but keyboard users cannot highlight the corresponding rectangle. | Provide focusable rows and equivalent focus highlighting. Announce the app, destination and size once. Tab through overlapping targets and verify Escape cancels without movement. |
| Medium | [Preview summary](../Sources/WindowryApp/Views/LayoutPreviewSheet.swift#L15) counts matches and missing windows. Launches and warnings appear after the moves in a scrolling region. Apply is the default action even when only a launch is planned. | Show launch and warning counts above the scroll area. Preview a launch-only recipe and a long partial match. The consequence of Return should be clear before scrolling. |
| Medium | [Switcher settings](../Sources/WindowryApp/Views/WorkspaceSettings.swift#L170) presents horizontal persistence and sizing even in vertical mode. Adjusting them has no visible effect on the active style. | Show them with horizontal style or group under an explicit horizontal heading. Preserve choices when changing styles. |
| Polish | The [rules list](../Sources/WindowryApp/Views/WorkspaceSettings.swift#L44) gives the bundle identifier first priority in a single row alongside action, ordering, Edit and Remove. Long identifiers compete with actions. | Lead with the app name and keep the identifier available for disambiguation. Stress-test a long identifier at minimum width and check that each action names the correct rule in VoiceOver. |

## Surface review

| Area | Keep | Next check |
| --- | --- | --- |
| Menu bar and General | Native Settings and Quit shortcuts, direct Manage Layouts route, separate permission states | With a denied grant, distinguish opening macOS settings from returning to Windowry. Check confirmation and recovery for each reset. |
| Setup | Fixed navigation and visible step count. The login choice has its own final step. | Reopening setup with remapped shortcuts should reflect the actual keys. Verify which choices apply immediately and which wait for Finish Setup. |
| Settings shell | Headings, aligned cards and the bounded reading column hold together across widths. | Dark sidebar text looked unusually dark in offscreen renders. Verify on a live glass surface before changing colours. Measure normal text at 4.5 to 1 and meaningful boundaries at 3 to 1, including increased contrast. |
| Windows, Snap Assist and Auto Flow | Shared arrangement control and spacing illustration. At minimum width the diagram moves below the spacing choices. | Check edge dragging, all eight positions, fit warnings and persistent display settings after reconnect. |
| Snap preview and Suggestions | An accent outline, a second edge and an explicit selection mark help separate targets. Selection updates disable animation. | Compare bright and dark wallpapers, reduced transparency, keyboard-only selection and pointer movement after a pause. Avoid adding a hover fade. |
| Dock Preview | Truncated titles retain the full accessible label. Minimise and close are distinct actions. | Verify one spoken activation target per card, keyboard access to secondary actions, side Dock placement and cancellation of stale peeks. |
| Window Switcher | Selected traits, labelled search clearing and adaptive grid sizing support fast switching. | Check empty results, manual sizing, modifier release and focus return. Compare first preview, all previews and cached open separately. |
| Layouts and Shortcuts | The empty layout state explains how to start. Keycaps form a stable column. | Exercise launch-only and partial matches, undo, duplicate shortcuts, recording cancellation and system-reserved keys. |
| About | App identity, update action and project links are separated from optional support. | Verify destinations in a packaged build and keep external navigation explicit. |

## Release follow-up

No new latency benchmark was run for this documentation change. The earlier build 62 comparison measured fresh thumbnail completion at 102.15 ms median and 147.30 ms p95 versus 104.35 and 144.82 ms for build 61. This measures controller to task completion. It cannot establish perceived input latency. Keep that distinction when testing motion.

Live VoiceOver output, keyboard traversal, Accessibility Inspector contrast, Reduce Motion, Reduce Transparency, Increase Contrast, actual desktop glass and multi-display recovery remain unverified in this review. Record each result against the signed candidate before calling the review complete. Keep personal window titles and desktop images out of the repository.


## Build 63 follow-up

All six findings have implementation changes. Rule removal uses confirmation. The list uses installed names with bundle IDs in help and falls back to identifiers for unavailable apps. Setup and Settings share instructions derived from both shortcuts and sticky mode. Horizontal controls retain their preferences while hidden. Preview rows track keyboard, accessibility and pointer focus. App and warning counts remain outside the scrolling list.

| Scenario | Result |
| --- | --- |
| Signed upgrade | The release checks and 111 Swift tests passed. Both architectures matched build 62 signing requirements. Accessibility and Screen Recording stayed granted. |
| Rule recovery | A disposable three-rule fixture showed the app and action in the confirmation. Escape preserved TextEdit. Confirming removed only that middle rule. The long fallback identifier retained its full accessible name. |
| Preview | Tab advanced from Notes to Mail and Shift-Tab returned to Notes. The accessibility tree exposed the focused row’s destination and dimensions. A planned app opening changed the default button and displayed a count. |
| Switcher | On the installed app, vertical search hid the grid settings. Returning to horizontal preserved sticky and sizing values. Automated coverage exercises each modifier pair and both sticky states. |
| Appearance | Light and dark fixture renders inspected. Dark sidebar labels were legible on the live desktop. Increased contrast with reduced transparency showed solid surfaces and stronger selection and control outlines. General and Switcher remained navigable with reduced motion. |
| Remaining checks | VoiceOver startup speech was audible but individual row speech was inconclusive. Check spoken labels with VoiceOver fully configured. Numerical contrast certification and physical display reconnection remain outstanding. |

The system display options and VoiceOver were restored to their starting values. No saved user rules or layouts were changed.

## Build 64 contrast follow-up

In isolated 780 × 540 pt Switcher renders at 2× scale, the subtitle measured approximately 3.10 to 1 in light appearance and 6.37 to 1 in dark appearance. Settings and setup now use a shared secondary text colour. The same samples measured 5.84 to 1 and 8.43 to 1, respectively. The heading measured 12.49 to 1 and 11.55 to 1. These are local sRGB luminance estimates using the strongest foreground pixel against the median background of each text region. They cover the sampled text only. Glass, system controls, and other backgrounds require separate checks.
