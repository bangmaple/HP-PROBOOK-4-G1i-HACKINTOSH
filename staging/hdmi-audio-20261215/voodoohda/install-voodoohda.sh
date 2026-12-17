#!/bin/zsh
# VoodooHDA_BL late-probe build: install / gate / rollback. Run by the USER (no sudo needed: OCBOOT is user-writable).
# One change per boot. Touches only EFI/OC and EFI/OCXE (OCSAFE and OCGOP keep the stock kext as a fallback).
#   zsh install-voodoohda.sh status
#   zsh install-voodoohda.sh kext            # swap the kext (gate off = stock behaviour); backs up the stock kext
#   zsh install-voodoohda.sh gate 1          # boot-arg vhda-lateprobe=1 (STATESTS poll)   [config.plist edit]
#   zsh install-voodoohda.sh gate 2          # boot-arg vhda-lateprobe=2 (+ direct probe of codec address 2)
#   zsh install-voodoohda.sh gate-off        # remove the boot-arg
#   zsh install-voodoohda.sh rollback        # restore the stock kext (fa9cb9cc) and remove the boot-arg
#   DRY=1 zsh install-voodoohda.sh gate 1    # edit + ocvalidate temp copies only, write nothing on OCBOOT
set -euo pipefail
HERE="${0:A:h}"
EFI=/Volumes/OCBOOT/EFI
PROFILES=(OC OCXE)
NEW="$HERE/kext/VoodooHDA_BL.kext"
NEW_SHA=85d8ebc66dad09db4acf6bd1ad346c0ac401045daf0444d165a901df8711f855
STOCK_SHA=fa9cb9cc09fc3a587e274982fd05fd47dc450550fae72a4304c363d03b9ef952
PLIST_SHA=8e75f454483456dc75daf1e73b68f843a2637951424f98955dd43365f86fb37f
BACKUP="$HERE/stock-installed-backup/VoodooHDA_BL.kext"
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
BIN=Contents/MacOS/VoodooHDA_BL
TS=$(date +%Y%m%d-%H%M%S)
DRY="${DRY:-0}"
sha() { shasum -a 256 "$1" | awk '{print $1}'; }
die() { echo "ERROR: $*" >&2; exit 1; }
[ -d "$EFI" ] || die "OCBOOT not mounted"

status() {
  for P in OC OCXE OCSAFE OCGOP; do
    k="$EFI/$P/Kexts/VoodooHDA_BL.kext"; [ -d "$k" ] || continue
    s=$(sha "$k/$BIN"); case $s in $STOCK_SHA) n=stock;; $NEW_SHA) n=lateprobe;; *) n=UNKNOWN;; esac
    ba=$(/usr/libexec/PlistBuddy -c "Print :NVRAM:Add:7C436110-AB2A-4BBB-A880-FE41995C9F82:boot-args" "$EFI/$P/config.plist" 2>/dev/null | tr ' ' '\n' | grep -E '^(vhda-lateprobe=|-vhdalateprobe)' || echo none)
    echo "$P: kext ${s:0:8} ($n), Info.plist $(sha "$k/Contents/Info.plist" | cut -c1-8), gate boot-arg: $ba"
  done
}

swap_kext() {  # $1 = source kext, $2 = expected sha
  local src=$1 want=$2 dst
  [ "$(sha "$src/$BIN")" = "$want" ] || die "source $src sha mismatch"
  [ "$(sha "$src/Contents/Info.plist")" = "$PLIST_SHA" ] || die "source Info.plist differs from the installed one"
  for P in $PROFILES; do
    dst="$EFI/$P/Kexts/VoodooHDA_BL.kext"
    [ -d "$dst" ] || die "$dst missing"
    rm -rf "$dst"; cp -R "$src" "$dst"
    [ "$(sha "$dst/$BIN")" = "$want" ] || die "$P copy sha mismatch, restore from $BACKUP"
    echo "$P: VoodooHDA_BL ${want:0:8} in place; ocvalidate: $("$OCV" "$EFI/$P/config.plist" | tail -1)"
  done
}

edit_bootargs() {  # $1 = value or "" (remove)
  local val=$1 cfg tmp v
  mkdir -p "$HOME/hackintosh/backups"
  for P in $PROFILES; do
    cfg="$EFI/$P/config.plist"; tmp=$(mktemp -d)/config.plist
    cp "$cfg" "$tmp"
    /usr/bin/python3 -I - "$tmp" "$val" <<'PY'
import plistlib, sys
p, val = sys.argv[1], sys.argv[2]
d = plistlib.load(open(p, "rb"))
g = d["NVRAM"]["Add"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"]
args = [a for a in g["boot-args"].split() if not (a.startswith("vhda-lateprobe=") or a == "-vhdalateprobe")]
if val: args.append("vhda-lateprobe=" + val)
g["boot-args"] = " ".join(args)
dl = d["NVRAM"]["Delete"].setdefault("7C436110-AB2A-4BBB-A880-FE41995C9F82", [])
if "boot-args" not in dl: dl.append("boot-args")
plistlib.dump(d, open(p, "wb"), sort_keys=False)
PY
    v=$("$OCV" "$tmp" | tail -1)
    echo "$P temp copy: ocvalidate: $v"
    echo "$v" | grep -q "No issues found" || die "$P: ocvalidate failed on the temp copy, nothing written"
    if [ "$DRY" = 1 ]; then
      echo "$P (dry run) boot-args would be: $(/usr/libexec/PlistBuddy -c "Print :NVRAM:Add:7C436110-AB2A-4BBB-A880-FE41995C9F82:boot-args" "$tmp" | tr ' ' '\n' | grep vhda || echo '(no vhda arg)')"
    else
      cp "$cfg" "$HOME/hackintosh/backups/config-$P-vhda-lateprobe-$TS.plist"
      cp "$tmp" "$cfg"
      echo "$P: config.plist updated (backup ~/hackintosh/backups/config-$P-vhda-lateprobe-$TS.plist)"
    fi
  done
}

case "${1:-status}" in
  status) status ;;
  kext)
    [ "$DRY" = 1 ] && die "DRY only applies to gate edits"
    if [ ! -d "$BACKUP" ]; then
      [ "$(sha "$EFI/OC/Kexts/VoodooHDA_BL.kext/$BIN")" = "$STOCK_SHA" ] || die "EFI/OC kext is not the stock fa9cb9cc; back it up by hand"
      mkdir -p "${BACKUP:h}"; cp -R "$EFI/OC/Kexts/VoodooHDA_BL.kext" "$BACKUP"
      echo "stock kext backed up to $BACKUP"
    fi
    swap_kext "$NEW" "$NEW_SHA"; status ;;
  gate)
    case "${2:-}" in 1|2) ;; *) die "gate 1 or gate 2";; esac
    [ "$DRY" = 1 ] || [ "$(sha "$EFI/OC/Kexts/VoodooHDA_BL.kext/$BIN")" = "$NEW_SHA" ] || die "install the kext first (and boot it once)"
    edit_bootargs "$2"; [ "$DRY" = 1 ] || status ;;
  gate-off) edit_bootargs ""; [ "$DRY" = 1 ] || status ;;
  rollback)
    [ "$DRY" = 1 ] && die "DRY only applies to gate edits"
    [ -d "$BACKUP" ] || die "no backup at $BACKUP (OCSAFE/OCGOP still hold the stock kext: cp -R from there)"
    edit_bootargs ""
    swap_kext "$BACKUP" "$STOCK_SHA"; status ;;
  *) die "usage: status | kext | gate 1|2 | gate-off | rollback" ;;
esac
