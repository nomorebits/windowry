#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 nomorebits
#
# Runs Swift Testing tests. On CLT-only Macs the helper flags add the Testing.framework
# and lib_TestingInterop rpaths that plain `swift test` lacks without full Xcode.
# With full Xcode (or where the CLT framework directory is absent) plain `swift test` is used.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"
FW=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
LIB=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
if [[ "$DEVELOPER_DIR" == *CommandLineTools* && -d "$FW" ]]; then
  exec swift test \
    -Xswiftc -F -Xswiftc "$FW" \
    -Xlinker -F -Xlinker "$FW" \
    -Xlinker -rpath -Xlinker "$FW" \
    -Xlinker -rpath -Xlinker "$LIB" \
    "$@"
fi
exec swift test "$@"
