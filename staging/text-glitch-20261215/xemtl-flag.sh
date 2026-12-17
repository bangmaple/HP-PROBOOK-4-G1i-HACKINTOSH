#!/bin/bash
# text-glitch-20261215: A/B switches for the half-drawn text in WindowServer (XeMTLDriver = Honor's binary, d7b6dcaa).
# Only flag files the installed driver already reads (no binary change).  One switch per test, then log out/in or reboot.
#   bash      xemtl-flag.sh status
#   sudo bash xemtl-flag.sh pageoff-off   persistent /Library/GPUBundles/.xemtl-no-pageoff  (test A, survives reboot)
#   sudo bash xemtl-flag.sh pageoff-on    remove it (back to today)
#   sudo bash xemtl-flag.sh asyncup-off   /private/tmp/xemtl-no-async-tex-upload  (test B, until the next boot; log out/in)
#   sudo bash xemtl-flag.sh asyncup-on    remove it
set -euo pipefail
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
P=/Library/GPUBundles/.xemtl-no-pageoff; A=/private/tmp/xemtl-no-async-tex-upload
case "${1:-status}" in
status)
  for f in $P $A; do [ -e $f ] && echo "SET   $f" || echo "unset $f"; done
  echo "XeMTLDriver $(shasum -a 256 /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver | cut -c1-16)"
  grep -a -E 'page-off|async texture upload|didModifyData' /private/tmp/xemtl.log 2>/dev/null | tail -5 || true ;;
pageoff-off) need_root; : > $P; chmod 644 $P; echo "set $P -- reboot (or log out/in) so WindowServer restarts" ;;
pageoff-on)  need_root; rm -f $P; echo "removed $P -- reboot (or log out/in)" ;;
asyncup-off) need_root; : > $A; chmod 644 $A; echo "set $A -- log out and back in now (a reboot clears /private/tmp)" ;;
asyncup-on)  need_root; rm -f $A; echo "removed $A -- log out/in" ;;
*) sed -n 2,9p "$0"; exit 2 ;;
esac
