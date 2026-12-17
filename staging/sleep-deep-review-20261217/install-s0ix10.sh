#!/bin/bash
# sleep-deep-review-20261217: S0ixStandby patch 10 + SSDT-KBDLT (keyboard light / early display-off). The user runs it
# (no sudo). OCXE only. ONE change per boot.
#   bash install-s0ix10.sh status
#   bash install-s0ix10.sh s0ix          S0ixStandby 36c30a9c / ba1319f9 (10) / fa4c95ac (10b) -> f64f6124 (10c; inert without flags)
#   bash install-s0ix10.sh ssdt          add SSDT-KBDLT.aml (Darwin-only PEPD.KBLQ / KBLS helpers) to OCXE ACPI/Add
#   bash install-s0ix10.sh add -s0ixkbdprobe | add -s0ixdispoffearly   (s0ixkbbl dropped in 10b)
#   bash install-s0ix10.sh del <arg>     kill switch for one boot-arg
#   bash install-s0ix10.sh rollback      boot-args removed, SSDT entry removed, S0ixStandby 36c30a9c back
# Backs up config.plist to ~/hackintosh/backups/sleep-deep-review-20261217/, checks sha256, keeps boot-args < 1000
# bytes, runs ocvalidate. SDR_EFI / SDR_BK only for offline tests on a scratch EFI copy.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${SDR_EFI:-/Volumes/OCBOOT/EFI}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=${SDR_BK:-$HOME/hackintosh/backups/sleep-deep-review-20261217}
P=OCXE; CFG="$EFI/$P/config.plist"
NEW=f64f612485ff4d8d00d6281fef30983dfdb57ccfb7165cafab1427c3505b505e
P10B=fa4c95ac05e505c0e07f5ffb853c98b138584db56d0fd070f49cb875443e3dec   # patch 10b (light stayed on: WillSleep comes too late)
P10=ba1319f9dc6a2fe16a5769c1434032426cd3cd00c594143e82b9d563287ec04f   # patch 10 (12-17 12:04 boot panic with -s0ixdispoffearly)
OLD=36c30a9c6d9561cab7955bac2a2bac17924ebc0fca1cbc5b851bb79f432e7386
OLD_SRC=$HOME/hackintosh/usb/sleep-pc10-20261217/variants/s0ix-09/S0ixStandby.kext
SD="$EFI/$P/Kexts/S0ixStandby.kext"; SX="$SD/Contents/MacOS/S0ixStandby"
ARGS="-s0ixkbdprobe -s0ixdispoffearly"
OLDARGS="s0ixkbbl=0"   # patch 10 only; rollback still removes it
AML=SSDT-KBDLT.aml
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
validate() { if [ -x "$OCV" ]; then "$OCV" "$CFG" | tail -1; else echo "ocvalidate not found: $OCV"; fi; }
backup_cfg() { mkdir -p "$BK"; cp "$CFG" "$BK/config-$P-$(date +%Y%m%d-%H%M%S).plist"; }
cfgedit() {  # cfgedit <add|del|show> <token> | ssdt-add | ssdt-del
  /usr/bin/python3 -I - "$CFG" "$@" <<'PY'
import plistlib, sys
cfg, op = sys.argv[1], sys.argv[2]; tok = sys.argv[3] if len(sys.argv) > 3 else ""
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"; AML = "SSDT-KBDLT.aml"
p = plistlib.load(open(cfg, "rb")); ba = p["NVRAM"]["Add"][G]["boot-args"]; args = ba.split()
acpi = p["ACPI"]["Add"]; have = [e for e in acpi if e.get("Path") == AML]
if op == "show":
    mine = [a for a in args if a in ("-s0ixkbdprobe", "-s0ixdispoffearly") or a.startswith("s0ixkbbl=")]
    print("boot-args %d bytes; this kit: %s; %s %s" % (len(ba.encode()), " ".join(mine) or "none", AML,
          ("enabled" if have[0].get("Enabled") else "disabled") if have else "not in ACPI/Add")); sys.exit(0)
if op == "ssdt-add":
    if have: print("already in ACPI/Add"); sys.exit(0)
    acpi.append({"Comment": "sleep-deep-review-20261217: keyboard light helpers (Darwin only, used by S0ixStandby patch 10)",
                 "Enabled": True, "Path": AML})
elif op == "ssdt-del":
    if not have: print("not in ACPI/Add"); sys.exit(0)
    p["ACPI"]["Add"] = [e for e in acpi if e.get("Path") != AML]
else:
    key = tok.split("=")[0] + ("=" if "=" in tok else "")
    same = lambda a: a == tok or (key.endswith("=") and a.startswith(key))
    if op == "add":
        if any(same(a) for a in args): print("already there: %s" % tok); sys.exit(0)
        args.append(tok)
    else:
        if not any(same(a) for a in args): print("not there: %s" % tok); sys.exit(0)
        args = [a for a in args if not same(a)]
    new = " ".join(args)
    if len(new.encode()) > 1000: sys.exit("boot-args would be %d bytes (kernel truncates at 1023; keep < 1000): stop" % len(new.encode()))
    p["NVRAM"]["Add"][G]["boot-args"] = new
plistlib.dump(p, open(cfg, "wb")); print("%s %s done" % (op, tok))
PY
}
[ -f "$CFG" ] || { echo "$CFG not found (OCBOOT mounted?)" >&2; exit 1; }
case "${1:-status}" in
status)
  s=$(sha "$SX"); n=other; [ "$s" = "$OLD" ] && n="36c30a9c (patch 09)"; [ "$s" = "$NEW" ] && n="f64f6124 (patch 10c)"; [ "$s" = "$P10B" ] && n="fa4c95ac (patch 10b)"; [ "$s" = "$P10" ] && n="ba1319f9 (patch 10: replace with 10b, do not use -s0ixdispoffearly)"
  echo "$P: S0ixStandby $n; ACPI/$AML $( [ -f "$EFI/$P/ACPI/$AML" ] && echo present || echo absent)"; cfgedit show
  ioreg -r -c S0ixStandby -d1 -w0 | grep -E '"Keyboard light' || echo "no Keyboard light property (patch 10 not running or no flag)" ;;
s0ix)
  cur=$(sha "$SX"); [ "$cur" = "$NEW" ] && { echo "already installed"; exit 0; }
  [ "$cur" = "$OLD" ] || [ "$cur" = "$P10" ] || [ "$cur" = "$P10B" ] || { echo "installed S0ixStandby is ${cur:0:8}, expected 36c30a9c, ba1319f9 or fa4c95ac: stop (rebase patch 10c)" >&2; exit 1; }
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  backup_cfg; rm -rf "$SD"; cp -R "$HERE/s0ix-10/S0ixStandby.kext" "$SD"
  [ "$(sha "$SX")" = "$NEW" ] || { echo "copy check failed: run rollback" >&2; exit 1; }
  echo "S0ixStandby now f64f6124 (10c) in $P"; validate ;;
ssdt)
  [ "$(sha "$HERE/ssdt/$AML")" = "$(sed -n "s/^\([0-9a-f]\{64\}\)  ssdt\/$AML$/\1/p" "$HERE/SHA256SUMS")" ] || { echo "$AML sha mismatch" >&2; exit 1; }
  backup_cfg; cp "$HERE/ssdt/$AML" "$EFI/$P/ACPI/$AML"; cfgedit ssdt-add; cfgedit show; validate ;;
add|del)
  t=${2:-}; case " $ARGS " in *" $t "*) ;; *) echo "only these: $ARGS" >&2; exit 1;; esac
  [ "$1" = del ] || [ "$(sha "$SX")" = "$NEW" ] || { echo "run 's0ix' first" >&2; exit 1; }
  backup_cfg; cfgedit "$1" "$t"; cfgedit show; validate ;;
rollback)
  backup_cfg
  for t in $ARGS $OLDARGS; do cfgedit del "$t"; done
  cfgedit ssdt-del; rm -f "$EFI/$P/ACPI/$AML"
  if [ "$(sha "$SX")" != "$OLD" ]; then
    [ "$(sha "$OLD_SRC/Contents/MacOS/S0ixStandby")" = "$OLD" ] || { echo "$OLD_SRC is not 36c30a9c" >&2; exit 1; }
    rm -rf "$SD"; cp -R "$OLD_SRC" "$SD"
  fi
  echo "S0ixStandby $(sha "$SX" | cut -c1-8) in $P"; cfgedit show; validate ;;
*) sed -n 2,10p "$0"; exit 1 ;;
esac
echo "Reboot OCXE for it to take effect."
