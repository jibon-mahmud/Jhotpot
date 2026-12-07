#!/bin/bash
# One-time setup: creates a free, local, self-signed code-signing certificate named
# "ClipFlow Local Signing" in your login keychain. build_app.sh uses it automatically.
#
# Why: ad-hoc signatures change on every rebuild, so macOS treats each build as a new app and
# asks for Accessibility again. A stable certificate keeps the identity the same.
#
# The certificate never leaves this Mac and is only trusted for code signing.
# macOS will ask for your login password once, to trust the certificate.
set -euo pipefail

NAME="ClipFlow Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists and is valid. Nothing to do."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS="$(openssl rand -hex 16)"

cat > "$TMP/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
prompt = no
x509_extensions = ext
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

echo "Creating certificate…"
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null

# 3DES/SHA1 PKCS#12 so the macOS `security` tool can import it with OpenSSL 3+.
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -passout "pass:$PASS" -out "$TMP/identity.p12"

echo "Importing into your login keychain…"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "Trusting it for code signing (macOS will ask for your password)…"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "Done. \"$NAME\" is ready. Rebuild with scripts/build_app.sh."
    echo "Note: grant Accessibility one more time for the newly signed app; it will then persist."
else
    echo "The certificate was imported but is not yet valid for code signing." >&2
    echo "Open Keychain Access, find \"$NAME\", and set Trust > Code Signing to Always Trust." >&2
    exit 1
fi
