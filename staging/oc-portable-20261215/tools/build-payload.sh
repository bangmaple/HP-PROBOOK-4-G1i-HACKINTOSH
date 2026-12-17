#!/bin/bash
# Snapshot the macOS-side pieces that are installed now (the known-good state) into a payload that
# post-install.sh restores after a reinstall. No sudo needed: every source file is world-readable.
#   bash tools/build-payload.sh [OUTDIR]        default OUTDIR = <this kit>/payload
# Output: OUTDIR/payload.tar.gz (modes/owners kept, SIP 'restricted' flags dropped; safe on exFAT/FAT),
#         OUTDIR/payload.sha256 (per file), OUTDIR/spvcache.tar.gz (optional warm shader cache), OUTDIR/MANIFEST.txt
# Contains no serials, MLB, UUIDs, ROM, MAC addresses, fingerprints or user data.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$KIT/payload}"
LIST="$KIT/lib/manifest.txt"     # single source of truth shared with post-install.sh
[ -f "$LIST" ] || { echo "missing $LIST" >&2; exit 1; }
mkdir -p "$OUT"
T="$(mktemp "$OUT/.list.XXXXXX")"; trap 'rm -f "$T"' EXIT

n=0
while IFS= read -r line; do
  case "$line" in ''|'#'*) continue;; esac
  p="${line#* }"
  case "$p" in "~/"*) p="$HOME/${p#\~/}";; esac   # per-user item: stored as home/... (post-install.sh maps it back)
  [ -e "$p" ] || { echo "WARN: not installed, skipped: $p" >&2; continue; }
  printf '%s\n' "${p#/}" >> "$T"; n=$((n+1))
done < "$LIST"

# tar straight from / : bsdtar --no-fflags drops the SIP 'restricted' flag that ditto/cp -p cannot copy
COPYFILE_DISABLE=1 tar -C / --no-fflags --no-xattrs --no-mac-metadata -s ",^${HOME#/}/,home/," \
  --exclude 'Library/Application Support/ArlDmic/arldmicd.orig' \
  -czf "$OUT/payload.tar.gz" -T "$T"

# per-file hashes (relative paths, as post-install.sh verifies them after extraction)
( cd / && tar -tzf "$OUT/payload.tar.gz" | grep -v '/$' | while IFS= read -r f; do
    case "$f" in home/*) r="$HOME/${f#home/}";; *) r="/$f";; esac
    [ -f "$r" ] && [ ! -L "$r" ] && echo "$(shasum -a 256 "$r" | cut -d' ' -f1)  ./$f"; done ) | sort -k2 > "$OUT/payload.sha256"

if [ -d /Library/GPUBundles/xemtl/spvcache ]; then
  COPYFILE_DISABLE=1 tar -C /Library/GPUBundles/xemtl --no-fflags --no-xattrs --no-mac-metadata \
    --exclude '.fcwarm*' -czf "$OUT/spvcache.tar.gz" spvcache 2>/dev/null || echo "WARN: spvcache not fully readable" >&2
fi

{
  echo "built: $(date '+%F %T')  macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  echo "entries: $n   files: $(wc -l < "$OUT/payload.sha256" | tr -d ' ')"
  echo "payload.tar.gz sha256: $(shasum -a 256 "$OUT/payload.tar.gz" | cut -d' ' -f1)"
  [ -f "$OUT/spvcache.tar.gz" ] && echo "spvcache.tar.gz sha256: $(shasum -a 256 "$OUT/spvcache.tar.gz" | cut -d' ' -f1)"
  echo "kexts (CFBundleVersion, sha256[0:16] of the executable):"
  for k in /Library/Extensions/XeGfx*.kext /Library/Extensions/XeNative.kext; do
    b="$k/Contents/MacOS/$(basename "$k" .kext)"
    printf '  %-20s %-8s %s\n' "$(basename "$k")" \
      "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$k/Contents/Info.plist" 2>/dev/null)" \
      "$(shasum -a 256 "$b" | cut -c1-16)"
  done
  echo "XeMTLDriver: $(shasum -a 256 /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver | cut -c1-16)"
} > "$OUT/MANIFEST.txt"
cat "$OUT/MANIFEST.txt"
du -sh "$OUT"/*.tar.gz
