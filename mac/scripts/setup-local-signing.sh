#!/usr/bin/env bash
# Creates, once, a self-signed code-signing identity "Pointer AI Local Signing" in the login keychain.
# Builds signed with it look like the same app to macOS, so the Accessibility permission is granted
# once and kept across rebuilds. It is used only on this Mac. To remove it later:
#   security delete-identity -c "Pointer AI Local Signing"
set -euo pipefail
NAME="Pointer AI Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning | grep -q "$NAME"; then
  echo "\"$NAME\" already exists."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cfg" <<CFG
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
CFG

# macOS's own openssl (LibreSSL) writes a PKCS#12 file that `security import` accepts.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cfg" 2>/dev/null
PASS="pointer-local-$$"
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/identity.p12" -passout "pass:$PASS"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

# Forget the permission given to earlier ad-hoc builds, so the next grant is the last one.
tccutil reset Accessibility ai.pointer.mac >/dev/null 2>&1 || true

echo "Created \"$NAME\" in the login keychain."
echo "If macOS asks whether codesign may use the key, choose \"Always Allow\"."
