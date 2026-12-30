#!/bin/bash
# Makes the private key that signs Mo, once. It lives in its own keychain, apart from your passwords.
# It signs Mo on this Mac only. macOS does not treat it as trusted for anything else.
set -euo pipefail
folder="$HOME/Library/Application Support/Mickey/signing"
keychain="$folder/mickey.keychain-db"
if [ -f "$folder/identity" ]; then echo "The key already exists."; exit 0; fi
mkdir -p "$folder"; chmod 700 "$HOME/Library/Application Support/Mickey" "$folder"
umask 077
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
openssl rand -hex 24 > "$folder/password"
pass="$(cat "$folder/password")"
cat > "$work/cert.conf" <<'C'
[req]
distinguished_name = name
x509_extensions = ext
prompt = no
[name]
CN = Mickey.Agent on this Mac
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
C
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/cert.conf" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/key.p12" -passout "pass:$pass"
security create-keychain -p "$pass" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$pass" "$keychain"
security import "$work/key.p12" -k "$keychain" -P "$pass" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$keychain" >/dev/null
/usr/bin/openssl x509 -in "$work/cert.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$folder/identity"
echo "Key created."
