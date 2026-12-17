#!/usr/bin/env bash
# Creates a self-signed code-signing identity "NotchAnswer Local Signing" in
# the login keychain (10 years, RSA-3072, codeSigning EKU). Only /usr/bin/codesign
# may use its private key. Safe to re-run: does nothing if it already exists.
#
# Local use only: it gives a stable designated requirement so macOS keeps
# Screen Recording / Keychain grants across rebuilds. It is not a Developer ID
# and does not satisfy Gatekeeper on other Macs.
#
# Remove later with:
#   security delete-identity -c "NotchAnswer Local Signing" ~/Library/Keychains/login.keychain-db
set -euo pipefail

NAME="NotchAnswer Local Signing"
KC="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$KC" | grep -q "\"$NAME\""; then
  echo "'$NAME' already exists."; exit 0
fi

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
umask 077
cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
O = NotchAnswer (local)
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CNF
openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
  -keyout "$WORK/key8.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null
# macOS's importer wants the traditional RSA PEM, not PKCS#8 (OpenSSL 3+ default).
openssl rsa -in "$WORK/key8.pem" -traditional -out "$WORK/key.pem" 2>/dev/null
security import "$WORK/key.pem" -k "$KC" -t priv -f openssl -T /usr/bin/codesign
security import "$WORK/cert.pem" -k "$KC" -t cert
security find-identity -p codesigning "$KC" | grep "\"$NAME\""
