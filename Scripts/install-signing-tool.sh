#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Fetch before making signing credentials available. Pin each upstream archive.
set -euo pipefail
cd "$(dirname "$0")/.."
case "$(uname -m)" in
  arm64) arch=aarch64; digest=d1a532150adaf90048260d76359261aa716abafc45c53c5dc18845029184334a ;;
  x86_64) arch=x86_64; digest=14ef11bedd51a8d95eafd767939ae96d5900e5a61511bef75bb21db6e7c74140 ;;
  *) echo 'Unsupported signing host' >&2; exit 1 ;;
esac
version=0.29.0
base="apple-codesign-$version-$arch-apple-darwin"
mkdir -p build/sign-tools
cd build/sign-tools
if [[ ! -f "$base.tar.gz" ]]; then
  curl -fsSL --retry 3 "https://github.com/indygreg/apple-platform-rs/releases/download/apple-codesign%2F$version/$base.tar.gz" -o "$base.tar.gz"
fi
echo "$digest  $base.tar.gz" | shasum -a 256 -c -
tar -xzf "$base.tar.gz" --strip-components 1 "$base/rcodesign" "$base/COPYING"
