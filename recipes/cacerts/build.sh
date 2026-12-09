#!/bin/sh
# Install the pinned Mozilla CA bundle for the TLS clients.
set -eu

: "${SOURCE:?}" "${STAGING:?}" "${WORK:?}" "${VERSION:?}"

# The Mozilla extraction published by the curl project for 2026-11-05.  Every
# consumer reads the same trust store, so a changed bundle is a deliberate
# version bump, never a silent download.
sha256=427c064216761a1e72a8b30f0d954d08cb6e4435a82091fb865afd20c8497285
bundle=$(find "$SOURCE" -maxdepth 1 -name '*.pem' -print -quit)

[ -n "$bundle" ] || {
    echo "cacerts: the CA bundle is missing from the source" >&2
    exit 1
}

digest=$(sha256sum "$bundle" | awk '{print $1}')
[ "$digest" = "$sha256" ] || {
    echo "cacerts: CA bundle checksum mismatch: $digest" >&2
    exit 1
}

grep -q "BEGIN CERTIFICATE" "$bundle" || {
    echo "cacerts: the CA bundle carries no certificates" >&2
    exit 1
}

mkdir -p "$STAGING/etc/ssl/certs"
install -m 0644 "$bundle" "$STAGING/etc/ssl/certs/ca-certificates.crt"

# OpenSSL's default verify path is <openssldir>/cert.pem, and the images point
# openssldir at /etc/ssl; payloads cannot carry symlinks, so keep a real copy.
install -m 0644 "$bundle" "$STAGING/etc/ssl/cert.pem"
