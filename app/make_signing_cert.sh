#!/bin/bash
# Creates a self-signed code-signing certificate "Space-Clean Dev" in the login
# keychain, once per Mac. build_app.sh signs with it when it exists, so every
# build carries the same signature and macOS keeps the permissions it granted
# (Full Disk Access, folder access) instead of asking again after each build.
# usage: app/make_signing_cert.sh
set -euo pipefail

NAME="${SPACECLEAN_SIGN_IDENTITY:-Space-Clean Dev}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" > /dev/null 2>&1; then
    echo "O certificado \"$NAME\" já existe."
    exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/spaceclean-cert.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT # SAFE: scratch folder this script created

cat > "$WORK/cert.cnf" << EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2> /dev/null
# A throwaway password: the .p12 only lives in the scratch folder.
PASS="spaceclean-$RANDOM$RANDOM"
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/cert.p12" -passout "pass:$PASS" 2> /dev/null

security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign > /dev/null
echo "Certificado \"$NAME\" criado no seu Keychain de login."
