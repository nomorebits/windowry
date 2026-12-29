#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Update an existing locally signed installation. Never run as part of CI.
set -euo pipefail
cd "$(dirname "$0")/.."
app=/Applications/Windowry.app
identity="Windowry Local Signing"
hash=$(security find-identity -v -p codesigning | awk -F '"' -v id="$identity" '$2 == id {split($1, parts, " "); print parts[2]}')
[[ "$hash" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo "Expected exactly one $identity identity." >&2; exit 1; }
requirement="identifier \"io.github.nomorebits.windowry\" and certificate root = H\"$hash\""
verify_local() {
  [[ -d "$1" && ! -L "$1" ]] || { echo "Expected an app directory at $1" >&2; return 1; }
  codesign --verify --strict --deep --all-architectures -R="$requirement" "$1"
  codesign --verify --strict --all-architectures -R="certificate root = H\"$hash\"" "$1/Contents/CLI/windowry"
}
verify_local "$app"
WINDOWRY_SIGN_IDENTITY="$identity" ./Scripts/verify-release.sh
verify_local build/Windowry.app

# Stage on the destination volume for an atomic swap. Keep a verified backup.
stage=$(mktemp -d /Applications/.Windowry-update.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
ditto build/Windowry.app "$stage/Windowry.app"
verify_local "$stage/Windowry.app"
verify_local "$app"
backup=$(mktemp -d build/Windowry-backup.XXXXXXXX)
ditto -c -k --keepParent "$app" "$backup/Windowry.app.zip"
unzip -tq "$backup/Windowry.app.zip"
echo "Previous installation saved in $backup/Windowry.app.zip"
swift Scripts/InstallLocal.swift "$stage/Windowry.app"
