# Windowry — Feature Banner

![Windowry 1.0 feature banner](Windowry-Feature-Banner.png)

An original 2400 × 1200 promotional banner for Windowry 1.0, designed to be shared on GitHub, social previews, release posts and articles. It follows the pacing of a modern app feature card — brand block and benefit pills on the left, layered product artwork on the right — while using only Windowry's identity, copy and palette.

## Files

| File | Purpose |
|---|---|
| `Windowry-Feature-Banner.png` | Lossless RGB master, 2400 × 1200 (2:1), 8-bit sRGB — the master for sharing and scaling |
| `Windowry-Feature-Banner.jpg` | Same artwork as a progressive JPEG (~400 KB) for uploads with a 1 MB limit, such as GitHub's social preview |

## What the banner shows

**Left column**

- The Opaline **Cascade · Up-left** app icon and the SF Pro Rounded wordmark.
- Tagline: **More than window snapping.**
- Six rows of frosted feature pills: Snap Assist, Auto Flow, Window Switcher, Dock Preview, Tab Grouping, Layout Recipes, Custom Shortcuts, Smart Exclusions, Local CLI, Launch at Login, Local-first, and "And So Much More…".
- `github.com/nomorebits/windowry` and two dark badges: **Download for macOS · GitHub Releases** and **Free & open source · GPL-3.0-or-later**.

**Right column**

- A deep-aurora macOS desktop illustration with three Auto Flow tile slots: an editor (`LayoutTree.swift`), an inbox and a document/checklist pane with a floating Windowry **Tab bar** (Launch plan / Design notes / Checklist).
- A frosted Dock with eight original, abstract app icons; the mail-style app icon is magnified on hover.
- A foreground **Dock Preview** panel for the hovered app (`Relay · 3 windows`) with three titled window thumbnails, each with minimize and close controls.

The wallpaper sits on a periwinkle → lavender → lilac → rose gradient derived from the Opaline icon, with a very faint layer of Windowry shortcut glyphs as texture.

## Design notes

- **Canvas:** 2400 × 1200 px, rendered at 2× supersampling and downsampled with Lanczos for clean edges.
- **Typography:** SF Pro Rounded (Heavy/Bold) for the brand and pills, SF Pro for interface text, SF Mono for code and shortcut texture — all from macOS system fonts. No third-party fonts or stock artwork.
- **Palette:** deep ink `#181B42`, frosted white pills over the `#869CEC → #AF9FEE → #F4B0D1` gradient, dark glass UI in the icon's plum/midnight tones, and the icon's periwinkle, lavender, pink and mint accents.
- **Original UI artwork:** every window, icon, document and Dock Preview thumbnail is procedurally drawn for this banner. No real screenshots, user data, third-party app icons or trademarks are embedded; the apps and people shown (`Relay`, `Avery Lin`, etc.) are fictional illustrations of the real feature layouts (Auto Flow, Tab Grouping, Dock Preview).

## Provenance

Designed and procedurally rendered for Windowry in December 2026. The master was produced with a Python/Pillow generator and then exported to PNG and JPEG. If the copy or visuals are later revised, replace both files and keep them in sync.
