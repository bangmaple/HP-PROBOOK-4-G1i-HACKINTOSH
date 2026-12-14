#!/bin/bash
# Read-only evidence after a GT1 (media GT) boot. No sudo. Output: gt1-<time>.log next to this script.
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="$HERE/gt1-$(date +%Y%m%d-%H%M%S).log"
{
  echo "== boot"; sysctl -n kern.boottime
  echo "== nvram"; nvram xegfx-media-gt 2>&1; nvram xegfx-vt-oop 2>&1
  echo "== XeGfxGt"; ioreg -l -w0 -r -c XeGfxResident | grep -o '"XeGfxGt" = {[^}]*}'
  echo "== GT freq"; sysctl debug.xegfx_gt
  echo "== kernel XeGfx media/GuC/HuC/GSC lines this boot"
  /usr/bin/log show --last boot --style compact --predicate 'sender == "XeGfx"' 2>/dev/null \
    | grep -E 'M1|GT1|GuC|GUC|HuC|GSC|wedged|vcs|vecs|V2' | cut -c1-400
  echo "== XeMTL VT registration"; grep -a 'intelxe-vt' /tmp/xemtl.log 2>/dev/null | tail -20
  echo "== vtcheck2 -metal"; V="$HERE/../test/vtcheck2"; [ -x "$V" ] && "$V" -metal 2>&1 | head -80
} > "$OUT" 2>&1
echo "wrote $OUT"; grep -E 'XeGfxGt|M1 diag|load failed|media GT (up|absent|dropped)' "$OUT" | cut -c1-300
