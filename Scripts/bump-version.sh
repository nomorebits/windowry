#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 nomorebits
# Updates Windowry's version in both sources of truth, and optionally the build number.
# Usage: Scripts/bump-version.sh <x.y.z> [build]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERSION="${1:?usage: Scripts/bump-version.sh <x.y.z> [build]}"
python3 Scripts/check-policy.py version "$VERSION"
PLIST="App/Info.plist"
CURRENT_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")
BUILD="${2:-$((CURRENT_BUILD + 1))}"
if [[ ! "$BUILD" =~ '^[0-9]+$' ]]; then echo "invalid build number: $BUILD" >&2; exit 2; fi
perl -0pi -e 's/(public let windowryVersion = ")[^"]+(")/${1}'"$VERSION"'${2}/' Sources/WindowryKit/ControlProtocol.swift
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$PLIST"
echo "Windowry version → $VERSION (build $BUILD). Update CHANGELOG.md and docs before tagging."
