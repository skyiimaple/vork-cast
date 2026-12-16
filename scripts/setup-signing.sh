#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${1:-Vorkcast Local Dev}"
LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
SYSTEM_KEYCHAIN="/Library/Keychains/System.keychain"

TMPDIR_WORK="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_WORK"' EXIT

if /usr/bin/security find-identity -p codesigning | grep -q "\"$CERT_NAME\""; then
  echo "Certificate '$CERT_NAME' already exists in login keychain."
else
  cat > "$TMPDIR_WORK/openssl.cnf" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_distinguished_name
x509_extensions    = v3_codesign
prompt             = no

[ req_distinguished_name ]
CN = $CERT_NAME

[ v3_codesign ]
keyUsage         = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
subjectKeyIdentifier = hash
EOF

  echo "Generating local self-signed Code Signing certificate '$CERT_NAME'..."
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "$TMPDIR_WORK/openssl.cnf" \
    -keyout "$TMPDIR_WORK/key.pem" \
    -out "$TMPDIR_WORK/cert.pem" >/dev/null 2>&1

  P12_PASS="$(/usr/bin/openssl rand -hex 16)"
  /usr/bin/openssl pkcs12 -export \
    -out "$TMPDIR_WORK/cert.p12" \
    -inkey "$TMPDIR_WORK/key.pem" \
    -in "$TMPDIR_WORK/cert.pem" \
    -passout "pass:$P12_PASS" \
    -name "$CERT_NAME"

  echo "Importing certificate into $LOGIN_KEYCHAIN..."
  /usr/bin/security import "$TMPDIR_WORK/cert.p12" \
    -k "$LOGIN_KEYCHAIN" \
    -P "$P12_PASS" \
    -T /usr/bin/codesign \
    -T /usr/bin/security

  echo "Marking '$CERT_NAME' as trusted in user trust store..."
  /usr/bin/security add-trusted-cert -r trustRoot -p codeSign -k "$LOGIN_KEYCHAIN" "$TMPDIR_WORK/cert.pem"
fi

if /usr/bin/security dump-trust-settings -d 2>/dev/null | grep -q "$CERT_NAME"; then
  echo "Certificate '$CERT_NAME' is already trusted in System/Admin trust store."
else
  /usr/bin/security find-certificate -c "$CERT_NAME" -p "$LOGIN_KEYCHAIN" > "$TMPDIR_WORK/cert.pem"
  echo "Adding '$CERT_NAME' to System trust store (required for macOS TCC Accessibility & Full Disk Access)..."
  sudo /usr/bin/security add-trusted-cert -d -r trustRoot -p codeSign -k "$SYSTEM_KEYCHAIN" "$TMPDIR_WORK/cert.pem"
fi

if /usr/bin/security find-identity -v -p codesigning | grep -q "\"$CERT_NAME\"" && \
   /usr/bin/security dump-trust-settings -d 2>/dev/null | grep -q "$CERT_NAME"; then
  echo "Successfully configured local code signing identity: $CERT_NAME"
else
  echo "Warning: '$CERT_NAME' is not yet valid in both login keychain and System trust store." >&2
  /usr/bin/security find-identity -v -p codesigning || true
  exit 1
fi
