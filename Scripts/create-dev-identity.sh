#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 nomorebits
# Creates a local, self-signed code-signing certificate in the login keychain.
# Signing Windowry with a stable identity gives TCC a certificate-based designated
# requirement, so an Accessibility grant survives rebuilding the app. (Ad-hoc
# signatures are tied to the binary hash; every rebuild makes the grant stale.)
# The private key never leaves the login keychain; nothing is written to the repo.
set -euo pipefail

IDENTITY="${WINDOWRY_SIGN_IDENTITY:-Windowry Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"$IDENTITY\""; then
  echo "Signing identity \"$IDENTITY\" already exists."
  exit 0
fi

TMP="$(mktemp -d /tmp/windowry-identity.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

cat > openssl.cnf <<EOF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$IDENTITY
O=Windowry
OU=Local Development
[ext]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout dev.key -out dev.crt -days 3650 -config openssl.cnf >/dev/null 2>&1
/usr/bin/openssl pkcs12 -export -inkey dev.key -in dev.crt -out dev.p12 -name "$IDENTITY" -passout pass:windowry-local >/dev/null 2>&1

security import "$TMP/dev.p12" -k "$KEYCHAIN" -P windowry-local -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/dev.crt"

echo "Created and trusted local signing identity \"$IDENTITY\"."
security find-identity -v -p codesigning | grep -F "$IDENTITY" || true
echo "Rebuild with Scripts/build-app.sh — it will sign with this identity automatically."
