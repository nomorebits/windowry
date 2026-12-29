#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Sign already-built release binaries with the pinned public release identity only.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
app=build/Windowry.app
cert=App/WindowryRelease.crt
tmp=$(mktemp -d /tmp/windowry-sign.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
[[ -x build/sign-tools/rcodesign ]] || { echo "Run Scripts/install-signing-tool.sh first." >&2; exit 1; }
if [[ "${1:-}" == --local ]]; then
  cp "$HOME/Library/Application Support/nomorebits/Windowry Signing/release.p12" "$tmp/release.p12"
  export WINDOWRY_P12_PASSWORD=$(security find-generic-password -s io.github.nomorebits.windowry.release-signing -a nomorebits -w)
elif [[ $# == 0 ]]; then
  printf '%s' "${WINDOWRY_P12_BASE64:?Missing signing certificate}" | /usr/bin/base64 -D > "$tmp/release.p12"
  unset WINDOWRY_P12_BASE64
else
  echo 'Usage: sign-release.sh [--local]' >&2; exit 2
fi
# Reject missing or malformed input before importing the signing material.
[[ "${WINDOWRY_P12_PASSWORD:-}" =~ '^[0-9a-f]{64}$' ]] || { echo 'Missing or invalid signing password' >&2; exit 1; }
/usr/bin/openssl pkcs12 -in "$tmp/release.p12" -clcerts -nokeys -passin env:WINDOWRY_P12_PASSWORD |
  /usr/bin/openssl x509 -outform DER -out "$tmp/leaf"
/usr/bin/openssl x509 -in "$cert" -outform DER -out "$tmp/pin"
cmp "$tmp/pin" "$tmp/leaf" || { echo 'Release certificate mismatch' >&2; exit 1; }
identity=$(shasum -a 1 "$tmp/pin" | awk '{print $1}')
printf '%s' "$WINDOWRY_P12_PASSWORD" > "$tmp/password"
unset WINDOWRY_P12_PASSWORD
bundle=io.github.nomorebits.windowry
csreq -r "=identifier \"$bundle\" and certificate root = H\"$identity\"" -b "$tmp/app.req"
signer=build/sign-tools/rcodesign
"$signer" sign --timestamp-url none --p12-file "$tmp/release.p12" --p12-password-file "$tmp/password" \
  --code-requirements-file "$tmp/app.req" \
  "$app"
./Scripts/verify-signing.sh "$app"
