#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Verify the release signer and the same upgrade identity on both architectures.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/Windowry.app}
cert=App/WindowryRelease.crt
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
/usr/bin/openssl x509 -in "$cert" -checkend 0 -noout >/dev/null
/usr/bin/openssl x509 -in "$cert" -outform DER -out "$tmp/pin"
# Pin the complete DER certificate. The SHA-1 below is only the identifier used by macOS requirements.
[[ "$(shasum -a 256 "$tmp/pin" | awk '{print $1}')" == 270cc13c3cdae9f4c44af839a911931005134b3f23f0c7dc9047f2278218aa46 ]] || {
  echo "Unexpected certificate pin. Review signing continuity before rotating keys." >&2
  exit 1
}
identity=$(shasum -a 1 "$tmp/pin" | awk '{print $1}')
bundle=io.github.nomorebits.windowry
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == "$bundle" ]]
codesign --verify --deep --strict --all-architectures "$app"
for target in "$app" "$app/Contents/CLI/windowry"; do
  codesign --verify --strict --all-architectures "$target"
  id="\"$bundle\""
  if [[ "$target" != "$app" ]]; then id=windowry; fi
  for arch in arm64 x86_64; do
    prefix="$tmp/${target:t}-$arch-"
    codesign --display --arch "$arch" --extract-certificates="$prefix" "$target"
    cmp "$tmp/pin" "${prefix}0" || { echo "Unexpected release signer for $arch" >&2; exit 1; }
    requirement=$(codesign -d --arch "$arch" -r- "$target" 2>&1 | sed -n 's/^designated => //p')
    [[ "$requirement" == "identifier $id and certificate root = H\"$identity\"" ]] || {
      echo "Unexpected designated requirement for $arch: $requirement" >&2; exit 1
    }
  done
done
python3 - "$app" <<'PYTHON'
import pathlib, sys
for item in pathlib.Path(sys.argv[1]).rglob("*"):
    if item.is_symlink():
        sys.exit("Unexpected symlink in release bundle")
    if item.is_file():
        data = item.read_bytes()
        if any(token in data for token in (b"/Users/", b"/home/", b"PRIVATE KEY-----")):
            sys.exit("Private build metadata in release bundle: " + item.name)
PYTHON
echo "Verified nomorebits signing identity for both architectures."
