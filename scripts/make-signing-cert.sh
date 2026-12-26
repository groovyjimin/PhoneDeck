#!/bin/bash
# Makes the certificate that signs every PhoneDeck build on this Mac. macOS ties the privacy
# permissions to it, so they survive updates. Run once; does nothing if it already exists.
set -euo pipefail
name="PhoneDeck Local Signing"
if security find-certificate -c "$name" >/dev/null 2>&1; then echo "already there: $name"; exit 0; fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
chmod 700 "$work"
cat > "$work/c.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
pass="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/c.cnf" -keyout "$work/k.pem" -out "$work/c.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/k.pem" -in "$work/c.pem" -name "$name" -out "$work/i.p12" -passout "pass:$pass"
# Not exportable, and only codesign may use the key.
security import "$work/i.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$pass" -x -T /usr/bin/codesign
echo "made: $name"
