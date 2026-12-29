# Windowry interface specification

Windowry is a macOS menu bar app. Follow the [Apple Human Interface Guidelines for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) for interaction, keyboard behaviour, legibility and accessibility. Users should be able to identify the active window, understand a permission request and finish a common action without learning a new control.

## What informed the design

The units in this comparison belong to each source platform. Windowry uses the single point scale below.

| System | Spacing | Grid and resizing | Typography | Decision for Windowry |
| --- | --- | --- | --- | --- |
| Apple HIG | [System margins and proximity](https://developer.apple.com/design/human-interface-guidelines/layout) group related controls. | Respect window resizing, content bounds and familiar [macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) layouts. | [System text styles](https://developer.apple.com/design/human-interface-guidelines/typography) provide hierarchy, weight and legibility. | Keep native menus, alerts, controls, focus and [accessibility conventions](https://developer.apple.com/design/human-interface-guidelines/accessibility). |
| Material 3 | [8 dp grid](https://developer.android.com/design/ui/mobile/guides/layout-and-content/grids-and-units) for most components. | [Adaptive layouts](https://m3.material.io/foundations/layout) respond to [available window size](https://developer.android.com/develop/ui/compose/layouts/adaptive/use-window-size-classes). | [Display, headline, title, body and label](https://developer.android.com/develop/ui/compose/designsystems/material3) separate roles. | Use the space available to each panel to determine how much fits. |
| Fluent 2 | [4 px base](https://fluent2.microsoft.design/layout) accommodates compact groups. | Columns, gutters and margins adapt at breakpoints. | A [type ramp](https://fluent2.microsoft.design/typography) maps captions, body and titles to platform fonts. | Use fine increments for compact desktop rows and shared insets. |
| Carbon | [Named spacing tokens](https://carbondesignsystem.com/building-blocks/foundations/spacing/overview/) cover close and distant relationships. | The [2x grid](https://carbondesignsystem.com/elements/2x-grid/overview/) uses an 8 px mini unit and fixed or fluid columns. | [Productive and expressive styles](https://carbondesignsystem.com/elements/typography/overview/) suit different reading tasks. | Name recurring gaps and keep controls compact. |
| Atlassian | [8 px base with fractional steps](https://atlassian.design/foundations/spacing/). | [Responsive columns and gutters](https://atlassian.design/foundations/grid/) change with viewport width. | [Heading and body tokens](https://atlassian.design/foundations/typography/) keep repeated roles consistent. | Keep a visible difference between gaps within a row and between groups. |
| Ant Design | [8-unit layout rhythm](https://ant.design/docs/spec/layout/). | A [24-column grid](https://ant.design/components/grid/) changes spans at breakpoints. | [Type scale](https://ant.design/docs/spec/font/) combines size, weight and line height. | Align columns where users compare items. Settings needs only a sidebar and one reading column. |

## Shared measurements

[WindowryDesign.swift](../Sources/WindowryMac/WindowryDesign.swift) defines the custom spacing scale in **macOS points**. Use zero for touching edges. Choose a named value for every other custom gap or inset.

| UISpace | pt | Use |
| --- | ---: | --- |
| tight | 4 | Title to supporting text, adjacent tabs |
| related | 8 | Icon to label, sibling actions, Dock cards |
| row | 12 | Rows within a card, switcher grid gutters |
| group | 16 | Card inset, space between groups, popover inset |
| section | 20 | Settings vertical margins, switcher interior |
| page | 24 | Settings horizontal margins, setup outer inset |

Native controls determine their own intrinsic sizes. Offer Flush, Compact, Balanced and Roomy window spacing presets with a scaled two-window diagram and point-level adjustment. The default Compact preset uses an 8 pt inner gap and 4 pt outer margin. Display profiles can override both values. Glyphs, strokes, animation timing and user-configured window gaps have independent purposes. Use continuous corners with radii of 8 for items, 12 for cards, and 16 for large floating panels. Give custom icon buttons at least a 24 × 24 pt target.

Use rounded bold system Title for pages and Title 2 for the app name. Use semibold Title 3 for card titles, Headline for row headings, Body for controls, Callout for descriptions and Caption for metadata. Reserve monospaced text for shortcuts, identifiers and measurements. Let explanatory text wrap. Keep long window titles on one line with the full name available through help and accessibility.

## Layout by surface

- **Settings** opens at 880 × 640 and supports 780 × 540 or larger. Keep a 200 pt sidebar, a vertically scrolling detail area and a centred column up to 720 pt including its insets. Align headings and cards to the same leading edge. Use [SettingsSurface and ActionRow](../Sources/WindowryApp/Views/SettingsSurface.swift) for grouped controls and actions that need to stack.
- **General** separates startup and permissions. Label each permission, its status, whether it is required and the action to take. **Windows** shares the arrangement picker with setup and keeps exclusions together. **Switcher** and **Dock** show relevant style or preview options beside their labels.
- **Layouts** keeps naming and saving together. **Shortcuts** aligns keycaps in one column with descriptions beside them. **About** separates version and release actions from project links. Help popovers use a 352 pt width and wrap text.
- **Setup** uses a 640 × 540 window. Keep the step count and navigation visible while the body scrolls. Pair the progress indicator with text. Keep the primary action in the same place on every step.
- **Snap Suggestions** fills the exact next snap destination with a single lightly tinted Liquid Glass backdrop and a fine rim. Keep the backdrop and thumbnail content independent of the changing selection. The snap engine applies Outer margin once, including zero. Centre the preview rows and adapt the column count to the available width and height. Cap the page at four columns and three rows. Expose the destination to VoiceOver. Keep the dismissal button and any paging controls in the header. Put each window title and icon above its uncropped preview. Give idle cards a faint outline and use one neutral highlight and checkmark for the pointer, keyboard and Return target. Keep titles, icons and keyboard navigation available without Screen Recording. Handle pointer events immediately. Check for missed events at 60 Hz during movement and 15 Hz after 150 ms of inactivity. Stop polling on dismissal.
- **Window Switcher** fits one to five 164 × 156 pt tiles per row. Reserve the footer before sizing the scroll area. The searchable list shows up to eight 52 pt rows before scrolling. Keep selection visible when navigating. Prioritise navigation hints when space runs out.
- **Dock Preview** fits the available screen width beside the Dock. Centre a single card, scroll multiple cards horizontally and reserve space for the capture hint. **Floating tabs** use a 36 pt strip inside the pane, scroll to the active tab and expose separate select and close actions. Share measurements between SwiftUI and the AppKit panel.
- **Snap preview** follows the target rectangle. Keep a visible outline when transparency is reduced. **Menus, dialogs and text fields** use native AppKit sizing, keyboard handling and focus behaviour.

## Accessibility and review

Use semantic foreground and background colours. Pair selection with a checkmark or underline and expose selected state to assistive technology. Pair warnings with text. Label icon buttons by action and target. Give sliders a spoken label and value. Mark page and card titles as headings. Respect Reduce Motion, Increase Contrast and Reduce Transparency. Use [Liquid Glass](https://developer.apple.com/design/human-interface-guidelines/materials) for the inset Settings sidebar and the outer surfaces of the switcher and Dock previews. Keep the 8 pt sidebar inset inside its 200 pt column. Tint floating panels dark to protect text over bright windows. Keep settings cards and controls on stable backgrounds. Use solid surfaces when Reduce Transparency or Increase Contrast is enabled. Aim for at least 4.5:1 contrast for normal text and 3:1 for large text and meaningful control boundaries.

Before shipping a UI change, run `./Scripts/test.sh` and check these cases on macOS.

1. Inspect every Settings pane at minimum, default and wide sizes in both appearances. Open help, edit an exclusion, try a long recipe name and record or cancel a shortcut.
2. Walk through all three setup steps with permissions available and unavailable. Check that navigation stays reachable and the step count changes.
3. Try one and many windows, long titles, minimized windows, missing thumbnails, empty search results. Check a side Dock and a bottom Dock. Resize across a switcher column boundary.
4. Use keyboard navigation and VoiceOver to check focus order, labels, values, selection and dismissal. Check contrast with Accessibility Inspector. Repeat with increased contrast, reduced transparency and reduced motion, including over a bright desktop.

[Geometry regression tests](../Tests/WindowryKitTests/MacRegressionTests.swift) cover the switcher column boundary and compact Dock previews. Live focus, compositing and spoken feedback require a desktop check.
