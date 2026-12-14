#!/usr/bin/env bash
set -euo pipefail

# Download and verify Intel production-signed SOF IPC4 firmware for Arrow Lake-H (ACE 1.5)
# Upstream: https://github.com/thesofproject/sof-bin (release v2026.09.2)

SOF_TAG="v2026.09.2"
SOF_ARCHIVE="sof-bin-2026.09.2.tar.gz"
SOF_URL="https://github.com/thesofproject/sof-bin/releases/download/${SOF_TAG}/${SOF_ARCHIVE}"
SOF_MEMBER="sof-bin-2026.09.2/sof-ipc4/mtl/intel-signed/sof-mtl.ri"
EXPECTED_SHA256="4f3fb3fc57d2a2c90216d2a6195e24be54921c099395c9d2d019a14bbdc09250"

DST="${1:-/Library/Application Support/ArlDmic/sof-arl.ri}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sof-arl-fw.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

echo "Fetching ${SOF_URL}..."
curl -fsSL -o "$TMP/$SOF_ARCHIVE" "$SOF_URL"

echo "Extracting ${SOF_MEMBER}..."
tar -xzf "$TMP/$SOF_ARCHIVE" -C "$TMP" "$SOF_MEMBER"
SRC="$TMP/$SOF_MEMBER"

ACTUAL_SHA256="$(shasum -a 256 "$SRC" | awk '{print $1}')"
if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
  echo "SHA256 mismatch: expected $EXPECTED_SHA256, got $ACTUAL_SHA256" >&2
  exit 1
fi

mkdir -p "$(dirname "$DST")"
cp "$SRC" "$DST"
chmod 644 "$DST"
echo "Verified and installed firmware to: $DST (SHA256=$ACTUAL_SHA256)"
