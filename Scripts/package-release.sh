#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 nomorebits
# Packages build/Windowry.app into release zip + DMG.
# Usage: Scripts/package-release.sh [--skip-build]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [[ "${1:-}" != "--skip-build" ]]; then
  WINDOWRY_SIGN_IDENTITY=adhoc ./Scripts/build-app.sh release
  ./Scripts/install-signing-tool.sh
  ./Scripts/sign-release.sh --local
fi
./Scripts/verify-signing.sh build/Windowry.app
VERSION=$(sed -n 's/^public let windowryVersion = "\([^"]*\)"/\1/p' Sources/WindowryKit/ControlProtocol.swift)
APP="build/Windowry.app"
[[ -n "$VERSION" && "$("$APP/Contents/MacOS/Windowry" --version)" == "Windowry $VERSION" &&
   "$("$APP/Contents/CLI/windowry" --version)" == "windowry $VERSION" ]] || {
  echo "Rebuild the app and CLI before packaging this version." >&2
  exit 1
}
codesign --verify --deep --strict "$APP"
OUT="build/release"
mkdir -p "$OUT"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ZIP="Windowry-$VERSION-universal.zip"
DMG="Windowry-$VERSION.dmg"
SUMS="Windowry-$VERSION-SHA256.txt"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$STAGE/$ZIP"
ditto -x -k "$STAGE/$ZIP" "$STAGE/image"
./Scripts/verify-signing.sh "$STAGE/image/Windowry.app"
ln -s /Applications "$STAGE/image/Applications"
hdiutil create -quiet -volname "Windowry $VERSION" -srcfolder "$STAGE/image" -format UDZO "$STAGE/$DMG"
hdiutil verify -quiet "$STAGE/$DMG"
(
  cd "$STAGE"
  shasum -a 256 "$ZIP" "$DMG" > "$SUMS"
)
for file in "$ZIP" "$DMG" "$SUMS"; do
  mv -f "$STAGE/$file" "$OUT/$file"
done
(cd "$OUT" && shasum -a 256 -c "$SUMS")
