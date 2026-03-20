#!/usr/bin/env bash
# setup-signing.sh — Create a self-signed "Aspect Development" code signing certificate.
# Idempotent: exits early if the certificate already exists.

set -euo pipefail

CERT_NAME="Aspect Development"
KEYCHAIN="login.keychain-db"

# ---------------------------------------------------------------------------
# Step 1 — Check if the certificate already exists
# ---------------------------------------------------------------------------
if security find-identity -v -p codesigning | grep -q "\"${CERT_NAME}\""; then
    echo "Certificate '${CERT_NAME}' already exists. Nothing to do."
    exit 0
fi

echo "Creating self-signed certificate '${CERT_NAME}'..."

TMPDIR="$(mktemp -d)"
trap 'rm -rf "${TMPDIR}"' EXIT

KEY_FILE="${TMPDIR}/aspect.key"
CERT_FILE="${TMPDIR}/aspect.crt"
P12_FILE="${TMPDIR}/aspect.p12"
OPENSSL_CNF="${TMPDIR}/openssl.cnf"
P12_PASS="aspect-dev-tmp"

# ---------------------------------------------------------------------------
# Step 2 — Write an OpenSSL config with Code Signing EKU
# ---------------------------------------------------------------------------
cat > "${OPENSSL_CNF}" <<'OPENSSL_EOF'
[req]
default_bits       = 2048
prompt             = no
default_md         = sha256
distinguished_name = dn
x509_extensions    = v3_req

[dn]
CN = Aspect Development

[v3_req]
subjectKeyIdentifier = hash
basicConstraints     = critical,CA:FALSE
keyUsage             = critical,digitalSignature
extendedKeyUsage     = critical,codeSigning
OPENSSL_EOF

# ---------------------------------------------------------------------------
# Step 3 — Generate key and self-signed certificate (10-year validity)
# ---------------------------------------------------------------------------
openssl req -x509 -newkey rsa:2048 -keyout "${KEY_FILE}" \
    -out "${CERT_FILE}" -days 3650 -nodes \
    -config "${OPENSSL_CNF}"

# ---------------------------------------------------------------------------
# Step 4 — Bundle into a PKCS#12 with an empty import passphrase
# ---------------------------------------------------------------------------
openssl pkcs12 -export -out "${P12_FILE}" \
    -inkey "${KEY_FILE}" -in "${CERT_FILE}" \
    -passout pass:${P12_PASS} -name "${CERT_NAME}" \
    -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg SHA1
echo "  PKCS12 created: $(wc -c < "${P12_FILE}") bytes"

# ---------------------------------------------------------------------------
# Step 5 — Import into the login keychain
# ---------------------------------------------------------------------------
security import "${P12_FILE}" \
    -k ~/Library/Keychains/"${KEYCHAIN}" \
    -P "${P12_PASS}" \
    -T /usr/bin/codesign \
    -T /usr/bin/security

# ---------------------------------------------------------------------------
# Step 6 — Trust the certificate for code signing
# ---------------------------------------------------------------------------
security add-trusted-cert \
    -d \
    -r trustRoot \
    -p codeSign \
    -k ~/Library/Keychains/"${KEYCHAIN}" \
    "${CERT_FILE}"

# ---------------------------------------------------------------------------
# Step 7 — Verify
# ---------------------------------------------------------------------------
echo ""
echo "Verifying certificate appears in codesigning identities:"
if security find-identity -v -p codesigning | grep -q "\"${CERT_NAME}\""; then
    echo "  OK — '${CERT_NAME}' is ready for use."
else
    echo "  ERROR: Certificate not found after import. Check Keychain Access for errors." >&2
    exit 1
fi
