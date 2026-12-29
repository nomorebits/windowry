#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 nomorebits
# Release gate: version sync, build, tests, lint, universal bundle, signing and network-link audit.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

fail() { echo "verify-release: $*" >&2; exit 1; }
VERSION=$(sed -n 's/^public let windowryVersion = "\([^"]*\)"/\1/p' Sources/WindowryKit/ControlProtocol.swift)
[[ -n "$VERSION" ]] || fail "could not read version from ControlProtocol.swift"
python3 Scripts/check-policy.py version "$VERSION"
python3 Tests/Repository/test_policy.py
PLIST_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' App/Info.plist)
[[ "$VERSION" == "$PLIST_VERSION" ]] || fail "version mismatch: ControlProtocol=$VERSION Info.plist=$PLIST_VERSION"
echo "==> Version $VERSION (build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' App/Info.plist))"

echo "==> Building package and running tests…"
swift build
./Scripts/test.sh

SWIFTLINT=$(command -v swiftlint || true)
[[ -x "$SWIFTLINT" ]] || SWIFTLINT="$HOME/.local/bin/swiftlint"
if [[ -x "$SWIFTLINT" ]]; then
  echo "==> SwiftLint…"
  "$SWIFTLINT" lint --disable-sourcekit --quiet --config .swiftlint.yml Sources Tests || fail "SwiftLint violations"
else
  echo "==> SwiftLint not installed — skipping lint (CI installs it)."
fi
if command -v swiftformat >/dev/null 2>&1; then
  echo "==> SwiftFormat lint…"
  swiftformat Sources Tests --lint --config .swiftformat || fail "SwiftFormat differences"
else
  echo "==> SwiftFormat not installed — skipping format lint (CI installs it)."
fi

echo "==> Building universal app…"
./Scripts/build-app.sh release
APP="build/Windowry.app"
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Windowry")
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || fail "app is not universal: $ARCHS"
CLI_ARCHS=$(lipo -archs "$APP/Contents/CLI/windowry")
[[ "$CLI_ARCHS" == *arm64* && "$CLI_ARCHS" == *x86_64* ]] || fail "CLI is not universal: $CLI_ARCHS"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")" == 26.0 ]] || fail "Expected macOS 26.0 minimum"
for binary in "$APP/Contents/MacOS/Windowry" "$APP/Contents/CLI/windowry"; do
  for architecture in arm64 x86_64; do
    minimum=$(otool -arch "$architecture" -l "$binary" | awk '$1 == "minos" {print $2}')
    [[ "$minimum" == 26.0 ]] || fail "$binary ($architecture) targets $minimum instead of 26.0"
  done
done
codesign --verify --deep --strict "$APP" || fail "code signature invalid"
for binary in "$APP/Contents/MacOS/Windowry" "$APP/Contents/CLI/windowry"; do
  codesign --verify --strict --all-architectures "$binary" || fail "invalid signature for $binary"
  links=$(otool -arch all -L "$binary") || fail "could not inspect $binary"
  if grep -qiE 'Network|CFNetwork|WebKit' <<< "$links"; then fail "networking framework linked in $binary"; fi
done
cmp -s Branding/AppIcon/Windowry.icns "$APP/Contents/Resources/Windowry.icns" || fail "bundle icns differs from Branding"
for resource in Windowry.icns StatusIcon.png StatusIcon@2x.png StatusIcon@3x.png LICENSE; do
  [[ -f "$APP/Contents/Resources/$resource" ]] || fail "missing bundle resource $resource"
done
for binary in "$APP/Contents/MacOS/Windowry" "$APP/Contents/CLI/windowry"; do
  [[ "$("$binary" --version)" == "Windowry $VERSION" || "$("$binary" --version)" == "windowry $VERSION" ]] || fail "version mismatch for $binary"
  "$binary" --help >/dev/null || fail "help failed for $binary"
done
echo "verify-release: all checks passed (Windowry $VERSION, $ARCHS)."
