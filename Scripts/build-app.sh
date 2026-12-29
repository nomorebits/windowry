#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 nomorebits
#
# Builds Windowry for arm64 + x86_64 with only the Xcode Command Line Tools,
# assembles a universal .app bundle and signs it.
#
# Usage: Scripts/build-app.sh [release|debug]
# Signing: WINDOWRY_SIGN_IDENTITY="Developer ID Application: …" (or "-" / "adhoc").
#          Defaults to the local self-signed "Windowry Local Signing" identity when present.
# Universal: always cross-builds both arm64 and x86_64 into separate scratch paths, so it
#            works identically on arm64 and x86_64 hosts (including GitHub macOS runners).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="${1:-release}"
if [[ "$CONFIG" != "release" && "$CONFIG" != "debug" ]]; then
  echo "usage: $0 [release|debug]" >&2
  exit 2
fi

DEPLOY=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" App/Info.plist)
ARM_TRIPLE="arm64-apple-macosx${DEPLOY}"
X86_TRIPLE="x86_64-apple-macosx${DEPLOY}"
ARM_SCRATCH=".build-arm64"
X86_SCRATCH=".build-x86"

build_arch() {
  local triple="$1" scratch="$2"
  echo "==> Building Windowry + windowry CLI ($CONFIG) for ${triple%%-*}…"
  swift build -c "$CONFIG" --triple "$triple" --scratch-path "$scratch" --product Windowry
  swift build -c "$CONFIG" --triple "$triple" --scratch-path "$scratch" --product windowry-cli
}

build_arch "$ARM_TRIPLE" "$ARM_SCRATCH"
build_arch "$X86_TRIPLE" "$X86_SCRATCH"

ARM_BIN="$ARM_SCRATCH/arm64-apple-macosx/$CONFIG/Windowry"
ARM_CLI="$ARM_SCRATCH/arm64-apple-macosx/$CONFIG/windowry-cli"
X86_BIN="$X86_SCRATCH/x86_64-apple-macosx/$CONFIG/Windowry"
X86_CLI="$X86_SCRATCH/x86_64-apple-macosx/$CONFIG/windowry-cli"
for binary in "$ARM_BIN" "$ARM_CLI" "$X86_BIN" "$X86_CLI"; do
  if [[ ! -f "$binary" ]]; then echo "missing binary: $binary" >&2; exit 1; fi
done

APP="$ROOT/build/Windowry.app"
echo "==> Assembling $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/CLI"
lipo -create "$ARM_BIN" "$X86_BIN" -output "$APP/Contents/MacOS/Windowry"
lipo -create "$ARM_CLI" "$X86_CLI" -output "$APP/Contents/CLI/windowry"
# Swift's release binaries still contain linker debug maps with absolute user paths.
if [[ "$CONFIG" == release ]]; then
  for binary in "$APP/Contents/MacOS/Windowry" "$APP/Contents/CLI/windowry"; do
    strip -S "$binary"
  done
fi
chmod +x "$APP/Contents/MacOS/Windowry" "$APP/Contents/CLI/windowry"
cp App/Info.plist "$APP/Contents/Info.plist"
cp Branding/AppIcon/Windowry.icns "$APP/Contents/Resources/Windowry.icns"
# Menu-bar template glyph: Cascade triple pane at 18/36/54 px.
cp Branding/AppIcon/MenuBar/StatusIcon.png "$APP/Contents/Resources/StatusIcon.png"
cp Branding/AppIcon/MenuBar/StatusIcon@2x.png "$APP/Contents/Resources/StatusIcon@2x.png"
cp Branding/AppIcon/MenuBar/StatusIcon@3x.png "$APP/Contents/Resources/StatusIcon@3x.png"
cp LICENSE "$APP/Contents/Resources/LICENSE"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# Stable local identity keeps certificate-based TCC requirements across rebuilds.
# WINDOWRY_SIGN_IDENTITY can name any codesigning identity in your keychain (e.g. a
# fork's own Developer ID for its own distribution); release jobs use an ad-hoc intermediate
# build and then Scripts/sign-release.sh before packaging.
SIGN_IDENTITY="${WINDOWRY_SIGN_IDENTITY:-Windowry Local Signing}"
IS_DEVELOPER_ID=0
if [[ "$SIGN_IDENTITY" == Developer\ ID* ]]; then IS_DEVELOPER_ID=1; fi
if [[ "$SIGN_IDENTITY" != "-" && "$SIGN_IDENTITY" != "adhoc" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"$SIGN_IDENTITY\""; then
  echo "==> Signing with identity: $SIGN_IDENTITY"
  SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
  if [[ "$IS_DEVELOPER_ID" == 1 ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
  else
    SIGN_ARGS+=(--timestamp=none)
  fi
  codesign "${SIGN_ARGS[@]}" "$APP/Contents/CLI/windowry" >/dev/null 2>&1
  codesign "${SIGN_ARGS[@]}" "$APP" >/dev/null 2>&1
else
  echo "==> Signing ad-hoc (stable identity '$SIGN_IDENTITY' not found)."
  echo "    Note: ad-hoc grants are tied to the binary hash — after rebuilding, reset Windowry's Accessibility entry and grant again."
  codesign --force --sign - --timestamp=none "$APP/Contents/CLI/windowry" >/dev/null 2>&1
  codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1
fi
codesign --verify --deep --strict "$APP"

echo "Built $APP"
echo "  architectures: $(lipo -archs "$APP/Contents/MacOS/Windowry") (app) / $(lipo -archs "$APP/Contents/CLI/windowry") (CLI)"
echo "  bundle size:   $(du -sh "$APP" | awk '{print $1}')"
echo "  CLI:           $APP/Contents/CLI/windowry"
