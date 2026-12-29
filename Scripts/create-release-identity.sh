#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# One-time bootstrap on the maintainer's Mac. Never run during an ordinary build.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
vault="$HOME/Library/Application Support/nomorebits/Windowry Signing"
cert=App/WindowryRelease.crt
service=io.github.nomorebits.windowry.release-signing
if [[ -e "$cert" || -e "$vault" ]] || security find-generic-password -a nomorebits -s "$service" >/dev/null 2>&1; then
  echo 'A release identity already exists. Restore it instead of rotating it.' >&2
  exit 1
fi
mkdir -p "$vault"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/identity.cnf" <<'EOF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=nomorebits Windowry Release
O=nomorebits
[ext]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
EOF
# Avoid passing a long-lived password in a process argument.
export WINDOWRY_P12_PASSWORD=$(/usr/bin/openssl rand -hex 32)
/usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -config "$tmp/identity.cnf" \
  -keyout "$tmp/key" -passout env:WINDOWRY_P12_PASSWORD -out "$tmp/public.crt"
/usr/bin/openssl pkcs12 -export -in "$tmp/public.crt" -inkey "$tmp/key" -name 'nomorebits Windowry Release' \
  -passin env:WINDOWRY_P12_PASSWORD -passout env:WINDOWRY_P12_PASSWORD -out "$tmp/release.p12"
printf 'add-generic-password -s %s -a nomorebits -w %s\n' "$service" "$WINDOWRY_P12_PASSWORD" | security -i >/dev/null 2>&1
[[ "$(security find-generic-password -s "$service" -a nomorebits -w)" == "$WINDOWRY_P12_PASSWORD" ]] || exit 1
mv "$tmp/release.p12" "$vault/release.p12"
install -m 644 "$tmp/public.crt" "$cert"
/usr/bin/openssl x509 -in "$cert" -noout -subject -issuer -dates -fingerprint -sha256
echo "Back up the encrypted release.p12 and its separate Keychain password securely."
