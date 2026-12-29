#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Cross-check two real signed builds. Live TCC checks are separate (Docs/Releasing.md).
set -euo pipefail
[[ $# == 2 ]] || { echo 'Usage: verify-upgrade.sh previous.app next.app' >&2; exit 2; }
for target in "$@"; do
  codesign --verify --strict --deep --all-architectures "$target"
done
for arch in arm64 x86_64; do
  older=$(codesign -d --arch "$arch" -r- "$1" 2>&1 | sed -n 's/^designated => //p')
  newer=$(codesign -d --arch "$arch" -r- "$2" 2>&1 | sed -n 's/^designated => //p')
  [[ -n "$older" && "$older" == "$newer" ]] || { echo "Different signing identities ($arch)" >&2; exit 1; }
  codesign --verify --strict --arch "$arch" -R="$older" "$2"
  codesign --verify --strict --arch "$arch" -R="$newer" "$1"
  hashes=$(for target in "$@"; do
    codesign -dvvv --arch "$arch" "$target" 2>&1 | sed -n 's/^CDHash=//p'
  done | sort -u | wc -l)
  [[ $hashes -eq 2 ]] || { echo "Expected two distinct builds ($arch)" >&2; exit 1; }
  echo "$arch: distinct builds satisfy each other's designated requirement"
done
