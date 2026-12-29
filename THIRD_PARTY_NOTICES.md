# Third-party notices

Windowry is licensed under **GPL-3.0-or-later** (see [`LICENSE`](LICENSE)).

## Runtime dependencies

Windowry has **no third-party Swift package dependencies**. It uses only Apple system frameworks that ship with macOS (SwiftUI, AppKit, ApplicationServices/Accessibility, Carbon HIToolbox, ScreenCaptureKit, CoreGraphics, Foundation, Combine, OSLog).

No Apple frameworks, binaries or SDK content are redistributed in this repository or in release artifacts.

## Artwork & fonts

- The app icon family (Cascade · Up-left) and menu-bar glyph are original procedural artwork created for Windowry and licensed with the project under GPL-3.0-or-later.
- Presentation sheets use the Mac’s system fonts (New York, Avenir Next) for rendering only; no font files are included or redistributed.
- `CODE_OF_CONDUCT.md` adapts the Contributor Covenant, version 2.1, available at <https://www.contributor-covenant.org/version/2/1/code_of_conduct.html>. Contributor Covenant is licensed under CC BY 4.0.

If a future version adds a third-party dependency, it must be license-compatible with GPL-3.0-or-later and recorded here with its copyright and license notice.

## Release tooling

The release scripts use [apple-codesign (rcodesign) 0.29.0](https://github.com/indygreg/apple-platform-rs/releases/tag/apple-codesign%2F0.29.0) on the signing host. The installer pins each macOS archive by SHA-256 and extracts the upstream COPYING file alongside the tool. Windowry downloads do not contain this tool.
