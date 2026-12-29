# Windowry — App Icon

**Final family:** **Cascade · Up-left** (concept A4), in two appearances.

![Windowry icon — Cascade Up-left, light and dark appearances](Windowry-Icon-Appearances.png)

## Files

| File | Purpose |
|---|---|
| `Windowry-Icon-Light-1024.png` | **Light appearance "Opaline"** — 1024 × 1024 RGBA master |
| `Windowry-Icon-Dark-1024.png` | **Dark appearance "Obsidian"** — 1024 × 1024 RGBA master |
| `Windowry-Icon-Appearances.png` | 2400 × 1340 presentation sheet comparing both appearances |
| `Windowry.icns` | macOS icon file built from the Light master (all standard sizes) |
| `Windowry.iconset/` | Source iconset: 10 PNGs, 16–1024 px (1x and 2x), used to build `Windowry.icns` |
| `Previews/Windowry-Icon-Light-on-Light.png` | Light master size strip (560 → 32 px) on a light surface |
| `Previews/Windowry-Icon-Light-on-Dark.png` | Light master size strip on a dark surface |
| `Previews/Windowry-Icon-Dark-on-Dark.png` | Dark master size strip on a dark surface |
| `Previews/Windowry-Icon-Dark-on-Light.png` | Dark master size strip on a light surface |
| `MenuBar/StatusIcon.png`, `StatusIcon@2x.png`, `StatusIcon@3x.png` | Menu-bar template glyph (18 / 36 / 54 px; alpha mask for black/white rendering) |
| `MenuBar/Windowry-StatusIcon-Preview.png` | Menu-bar glyph shown in light/dark bars at actual sizes and enlarged |

All PNGs are lossless, 8-bit sRGB with alpha. The 1024 masters have transparent corners and a baked soft ambient shadow.

## Design

Three overlapping, softly rounded **window panes** step away from each other in a calm diagonal cascade. The story is simple and legible at Dock size: a near window, a warm layer behind it, and a cool layer furthest back. No window controls or decorative ornaments — just the three panes, their light and their shadows.

| Layer | Light — Opaline | Dark — Obsidian |
|---|---|---|
| Body | Pearl-opal glass: rose pearl → lilac → periwinkle → ice blue, with soft pink and aqua blooms | Obsidian glass: near-black violet with magenta and blue underglows |
| **Front pane** (bottom-right) | Plum-obsidian glass: deep violet → indigo → ink | Luminous pearl glass: warm white → pale blue → lilac → pink |
| Middle pane | Sunset: amber → coral → raspberry → orchid → violet | Sunset: gold → coral → rose → violet |
| Back pane (top-left) | Aurora: teal → ocean → azure → indigo → orchid | Aurora: mint → aqua → periwinkle → violet |

**Cascade · Up-left** (A4) keeps the same pane geometry and palette as the original Cascade in every arrangement; only the stacking direction changes. The front pane sits at the bottom-right, with the middle and back panes receding up-left behind it.

### Menu-bar glyph

The menu-bar status item uses a dedicated **template glyph** of the same three staggered panes: back at top-left, middle in the centre, front at bottom-right (the A4 direction). It is intentionally simplified for 18 pt — three solid rounded panes with 0.86 pt knockout gaps, no gradients or shadows. The PNG carries alpha only (black pixels as mask), is marked `isTemplate = true`, and macOS renders it black or white to suit the menu-bar appearance and accessibility settings. Assets live in `MenuBar/` (`StatusIcon.png` 18 px, `@2x` 36 px, `@3x` 54 px). `AppDelegate` loads `StatusIcon` from the bundle and falls back to the old SF Symbol only if the resource is missing.

![Windowry menu-bar glyph preview](MenuBar/Windowry-StatusIcon-Preview.png)

### Geometry (1024 grid)

- **Canvas:** 1024 × 1024 px; **squircle body:** 824 × 824 px, centred at 512, 512 (100 px margins), continuous-corner superellipse `n = 5`.
- **Panes:** three landscape windows, each **386 × 292 px**, corner radius **58 px**, drawn at 2× supersampling and composited with soft directional shadows.
- **Positions (top-left of each pane):**
  - Front (plum/pearl): **394, 438** — bottom-right
  - Middle (sunset): **322, 366**
  - Back (aurora): **250, 294** — top-left
  - Each layer steps **72 px right and 72 px down** from the one behind it. Glyph bounds: x 250–780, y 294–730; centre 512, 512.
- **Gradients:** 135° diagonal material gradients (top-left key light to bottom-right shade). Each pane carries a soft top-left sheen, a gentle bottom darkening, a fine luminous rim and its own drop shadow. Front pane receives the brightest sheen and deepest shadow so the stack reads front-to-back.
- **No title-bar dots, no rotation, no glass-tile rim gradients:** clean Cascade panes for maximum clarity from 16 px upward.
- **Menu-bar template:** 18 pt logical size, panes 10.5 × 8 pt with 2.35 pt corners at offsets 2.45/2.4 pt; gap 0.86 pt; alpha-only mask.

### Palette stops

**Opaline (light)**
- Glass body: `#FFEEF7` → `#F8DEFA` → `#E0DCFF` → `#C4E2FE` → `#9AB2EC`
- Front pane (plum-obsidian): `#4E3E84` → `#322862` → `#201B46` → `#0A091C`
- Sunset (middle): `#F7A45C` → `#EE7270` → `#DA4E90` → `#A84ABA` → `#7044BE`
- Aurora (back): `#20AEB0` → `#2096CE` → `#3E74E4` → `#7062E0` → `#A666E8`

**Obsidian (dark)**
- Glass body: `#1E1E32` → `#141423` → `#0C0C18` → `#07070E` → `#030308`
- Front pane (pearl): `#FFFAF0` → `#F0F4FF` → `#D6E4FF` → `#CEC6FF` → `#F2CCFA`
- Sunset (middle): `#FFDE98` → `#FFA878` → `#F66E8E` → `#CE5CBC` → `#985AD6`
- Aurora (back): `#90FFE2` → `#68E4F6` → `#70ACFF` → `#9686FF` → `#CA86FF`

## macOS usage (current Xcode-free workflow)

- **Ready now:** `Windowry.icns` (built from the Light master with `sips`/Pillow and `iconutil`) and its source `Windowry.iconset/`. In a hand-assembled app bundle, put `CFBundleIconFile = Windowry` in `Info.plist` and copy `Windowry.icns` into `Contents/Resources/`.
- With the legacy `.icns`, macOS (including the Dock on macOS 26) shows the Light **Opaline** appearance. The dark **Obsidian** master and automatic light/dark switching need an asset catalog (`AppIcon.appiconset` with a Dark appearance) or an Icon Composer `.icon` file — both require Xcode/`actool`, which this machine does not have. They are optional and can be added later by a contributor with Xcode.
- **Future Xcode:** add both 1024 masters to `AppIcon.appiconset` — Light/Default slot → `Windowry-Icon-Light-1024.png`; Dark appearance slot → `Windowry-Icon-Dark-1024.png`.
- The 1024 masters here are the sources of truth. If they change, regenerate the iconset (resize each slot with LANCZOS) and rebuild `Windowry.icns` with `iconutil -c icns Windowry.iconset -o Windowry.icns`.

## Provenance

Designed and procedurally rendered for Windowry in December 2026. Cascade · Up-left was selected by the owner from six Cascade arrangements after an initial exploration of staggered-pane concepts. The masters contain no third-party artwork, fonts or photography; the presentation sheet's typography uses the Mac's system fonts (New York and Avenir Next). Earlier concept and arrangement files were removed from the repository after selection.
