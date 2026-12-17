#!/bin/zsh
# hdmi-audio-x3-20261215: HDMI/DP audio to the X3/X4 extended displays (DELL on HDMI-A-1 pipe B, LG on USB-C DP pipe C).
# Two parts, each opt-in, ONE CHANGE PER BOOT:
#   XeGfx core: this kit no longer installs cores. The audio patch (this kit's patches/22) is patch 23 of the display
#     kit ~/hackintosh/usb/extdisp-extend-20261215, and its cores carry it (c06d7fce core-x4, 0fa8f707, 38354209,
#     a7f550ca). The audio code is gated by NVRAM xegfx-disp-audio (absent = no audio register touched).
#   VoodooHDA_BL aaf007d6 (x3k: pin4 keeps cvt3, ALC236 headset-mode coefs; per-pin unshare fix; + ALC236 HP coef init, unshare at activation; + converter unsharing, HP pin enable, diag; + "External Macbook Headphone"; + software volume/mute on HDMI/DP; + converters go to pins with a sink (TC ports on pin 11+); + headset mic only when plugged; + ELD names, ioreg VoodooHDA-HDMI state, presence-or-ELD-valid on entries 0-3 at engine creation, "Internal Macbook Speaker") = staged late-probe build 85d8ebc6 + x3 (device-entry select, wake re-arm, mode 3 relink with
#     codec-wake override), Info.plist = the installed one (4100fd34, AllowMSI=false). Gated by boot-arg vhda-lateprobe=N
#     in OC + OCXE.
#
#   zsh       install-hdmi-audio-x3.sh status
#   zsh       install-hdmi-audio-x3.sh core               # check only: the installed core must carry the audio patch
#   sudo zsh  install-hdmi-audio-x3.sh audio 1|2|3|off    # NVRAM xegfx-disp-audio; reboot
#   zsh       install-hdmi-audio-x3.sh vhda-kext          # VoodooHDA aaf007d6 (x3k) into EFI/OC + EFI/OCXE; reboot
#   zsh       install-hdmi-audio-x3.sh vhda-gate 1|2|3|off  # boot-arg vhda-lateprobe (OC + OCXE config.plist); reboot
#   DRY=1 zsh install-hdmi-audio-x3.sh vhda-gate 3        # temp copies + ocvalidate only
#   zsh       install-hdmi-audio-x3.sh vhda-rollback      # gate off + the backed-up kext (fa9cb9cc, plist 4100fd34)
# Core rollback belongs to the display kit (extdisp-extend-20261215); 'audio off' turns the core audio code off.
# OCSAFE and OCGOP are never touched (stock VoodooHDA, no gate): the fallback profiles.
set -euo pipefail
HERE="${0:A:h}"
LE_CORE=/Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx
# cores that carry the audio patch (display kit cores + this kit's reference core/)
AUDIO_CORES=(
  c06d7fcec5584687f9c33c0637c4eb933505e8ef804c74360dc30b39617b5dd1   # core-x4 (rev2+hotplug+audio+S2+sleep+X3p+X4, fastclose last)
  0fa8f707a2b3d63d209bfbb678bb3566f30a7d8daee3bd8ddc401819e9edd84f   # core-merged (rebuilt)
  38354209cc8d0c51f894fda6879ead7c7eb56a7e048854cc89831095b99691fb   # core-x3p
  a7f550ca94f22faa025eb9e4f8ee11429e9efcb1e597360b488ad8f44515ef78   # core-merged (first build)
  3fa2fd321b9763d5e824cc82aac2d8d67b84c8c4061538ec2de5576d60d43cd6   # this kit's core/ (afac5f62 + audio only)
)
EFI=/Volumes/OCBOOT/EFI
PROFILES=(OC OCXE)
VBIN=Contents/MacOS/VoodooHDA_BL
VNEW="$HERE/voodoohda/kext/VoodooHDA_BL.kext"
VNEW_SHA=aaf007d6bac4ba2adadeb46624426bee42576e52de491d7598ba81246cd0187c
VSTOCK_SHA=fa9cb9cc09fc3a587e274982fd05fd47dc450550fae72a4304c363d03b9ef952
VPLIST_SHA=4100fd34a4851156394d4ef8122c93bbe398e6863a36514057c62e4b22875ed6   # installed Info.plist, AllowMSI=false
VBACKUP="$HERE/voodoohda/installed-backup/VoodooHDA_BL.kext"
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
[ -n "${SUDO_USER:-}" ] && OCV="$(eval echo ~"$SUDO_USER")/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
GUID=7C436110-AB2A-4BBB-A880-FE41995C9F82
TS=$(date +%Y%m%d-%H%M%S)
DRY="${DRY:-0}"
sha() { [ -f "$1" ] && shasum -a 256 "$1" | awk '{print $1}' || echo absent; }
die() { echo "ERROR: $*" >&2; exit 1; }
need_root() { [ "$(id -u)" -eq 0 ] || die "run with sudo"; }
verify_bundle() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || die "SHA256SUMS mismatch: staged files changed"; }
has_audio_core() { local c x; c=$(sha "$LE_CORE"); for x in $AUDIO_CORES; do [ "$c" = "$x" ] && return 0; done; return 1; }
vstatus() {
  local P k s n ba
  for P in OC OCXE OCSAFE OCGOP; do
    k="$EFI/$P/Kexts/VoodooHDA_BL.kext"; [ -d "$k" ] || continue
    s=$(sha "$k/$VBIN"); case $s in $VSTOCK_SHA) n=stock;; $VNEW_SHA) n=hdmi-audio-x3k;; dfec46f3*) n=hdmi-audio-x3j;; cfef8281*) n=hdmi-audio-x3i;; d2627c4d*) n=hdmi-audio-x3h;; 5e9a81a7*) n=hdmi-audio-x3g;; 3431d79c*) n=hdmi-audio-x3f;; b9ac5232*) n=hdmi-audio-x3e;; 0d725de0*) n=hdmi-audio-x3d;; 4cf29ec2*) n=hdmi-audio-x3c;; 3c2c6b46*) n=hdmi-audio-x3b;; e1414509*) n=hdmi-audio-x3;; 85d8ebc6*) n=lateprobe-v1;; *) n=UNKNOWN;; esac
    ba=$(/usr/libexec/PlistBuddy -c "Print :NVRAM:Add:$GUID:boot-args" "$EFI/$P/config.plist" 2>/dev/null | tr ' ' '\n' | grep -E '^(vhda-lateprobe=|-vhdalateprobe)' || echo none)
    echo "  $P: VoodooHDA ${s:0:8} ($n), Info.plist $(sha "$k/Contents/Info.plist" | cut -c1-8), gate: $ba"
  done
}
vswap() {  # vswap <kext> <sha>
  local src=$1 want=$2 dst P
  [ "$(sha "$src/$VBIN")" = "$want" ] || die "source $src sha mismatch"
  [ "$(sha "$src/Contents/Info.plist")" = "$VPLIST_SHA" ] || die "source Info.plist is not the installed one (4100fd34, AllowMSI=false)"
  for P in $PROFILES; do
    dst="$EFI/$P/Kexts/VoodooHDA_BL.kext"
    [ -d "$dst" ] || die "$dst missing"
    rm -rf "$dst"; cp -R "$src" "$dst"
    [ "$(sha "$dst/$VBIN")" = "$want" ] || die "$P copy sha mismatch, restore from $VBACKUP"
    echo "$P: VoodooHDA_BL ${want:0:8} in place; ocvalidate: $("$OCV" "$EFI/$P/config.plist" | tail -1)"
  done
}
vgate() {  # vgate <1|2|3|""> : boot-arg vhda-lateprobe in OC + OCXE (temp copy, ocvalidate, then copy)
  local val=$1 P cfg tmp v
  mkdir -p "$HOME/hackintosh/backups"
  for P in $PROFILES; do
    cfg="$EFI/$P/config.plist"; tmp=$(mktemp -d)/config.plist
    cp "$cfg" "$tmp"
    /usr/bin/python3 -I - "$tmp" "$val" "$GUID" <<'PY'
import plistlib, sys
p, val, guid = sys.argv[1], sys.argv[2], sys.argv[3]
d = plistlib.load(open(p, "rb"))
g = d["NVRAM"]["Add"][guid]
args = [a for a in g["boot-args"].split() if not (a.startswith("vhda-lateprobe=") or a == "-vhdalateprobe")]
if val: args.append("vhda-lateprobe=" + val)
g["boot-args"] = " ".join(args)
if len(g["boot-args"]) > 1000: sys.exit("boot-args would be %d chars (kernel limit 1023)" % len(g["boot-args"]))
dl = d["NVRAM"]["Delete"].setdefault(guid, [])
if "boot-args" not in dl: dl.append("boot-args")
plistlib.dump(d, open(p, "wb"), sort_keys=False)
PY
    v=$("$OCV" "$tmp" | tail -1)
    echo "$P temp copy: ocvalidate: $v"
    echo "$v" | grep -q "No issues found" || die "$P: ocvalidate failed on the temp copy, nothing written"
    if [ "$DRY" = 1 ]; then
      echo "$P (dry run) vhda boot-arg would be: $(/usr/libexec/PlistBuddy -c "Print :NVRAM:Add:$GUID:boot-args" "$tmp" | tr ' ' '\n' | grep vhda || echo '(none)')"
    else
      cp "$cfg" "$HOME/hackintosh/backups/config-$P-hdmi-audio-x3-$TS.plist"
      cp "$tmp" "$cfg"
      echo "$P: config.plist updated (backup ~/hackintosh/backups/config-$P-hdmi-audio-x3-$TS.plist)"
    fi
  done
}

case "${1:-status}" in
status)
  c=$(sha "$LE_CORE")
  has_audio_core && a="carries the audio patch" || a="NO audio patch"
  echo "XeGfx core on disk: ${c:0:8} ($a)"
  for k in xegfx-disp-kms xegfx-disp-ext xegfx-disp-extend xegfx-disp-audio; do
    echo "  nvram $k: $(nvram $k 2>/dev/null | awk '{print $2}' || true)"; done
  echo "  running boot-arg: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(vhda-lateprobe=|-vhdalateprobe)' || echo none)"
  [ -d "$EFI" ] && vstatus || echo "  (OCBOOT not mounted)" ;;
core)
  has_audio_core && echo "core on disk $(sha "$LE_CORE" | cut -c1-8) carries the audio patch: nothing to install." \
    || die "core on disk $(sha "$LE_CORE" | cut -c1-8) is not a known audio core; install one with ~/hackintosh/usb/extdisp-extend-20261215" ;;
core-restore)
  die "removed: cores belong to ~/hackintosh/usb/extdisp-extend-20261215 now (its rollback). Use 'audio off' to turn the core audio code off" ;;
audio)
  need_root
  case "${2:-}" in
  1|2|3) has_audio_core || die "core on disk $(sha "$LE_CORE" | cut -c1-8) has no audio patch"
         nvram xegfx-disp-audio=%0${2}%00%00%00; echo "xegfx-disp-audio = $2. Reboot (monitors connected before power-on)." ;;
  off)   nvram -d xegfx-disp-audio 2>/dev/null || true; echo "xegfx-disp-audio deleted. Reboot." ;;
  *) die "audio 1|2|3|off" ;;
  esac ;;
vhda-kext)
  [ -d "$EFI" ] || die "OCBOOT not mounted"; verify_bundle
  if [ ! -d "$VBACKUP" ]; then
    [ "$(sha "$EFI/OC/Kexts/VoodooHDA_BL.kext/$VBIN")" = "$VSTOCK_SHA" ] || die "EFI/OC VoodooHDA is not the stock fa9cb9cc; back it up by hand"
    [ "$(sha "$EFI/OC/Kexts/VoodooHDA_BL.kext/Contents/Info.plist")" = "$VPLIST_SHA" ] || die "EFI/OC VoodooHDA Info.plist is not 4100fd34"
    mkdir -p "${VBACKUP:h}"; cp -R "$EFI/OC/Kexts/VoodooHDA_BL.kext" "$VBACKUP"
    echo "installed kext backed up to $VBACKUP"
  fi
  vswap "$VNEW" "$VNEW_SHA"; vstatus
  echo "Reboot. Without the boot-arg this build runs the stock code paths." ;;
vhda-gate)
  [ -d "$EFI" ] || die "OCBOOT not mounted"
  case "${2:-}" in
  1|2|3) [ "$DRY" = 1 ] || [ "$(sha "$EFI/OC/Kexts/VoodooHDA_BL.kext/$VBIN")" = "$VNEW_SHA" ] || die "run vhda-kext first (and boot it once)"
         vgate "$2" ;;
  off)   vgate "" ;;
  *) die "vhda-gate 1|2|3|off" ;;
  esac
  [ "$DRY" = 1 ] || vstatus ;;
vhda-rollback)
  [ -d "$EFI" ] || die "OCBOOT not mounted"
  [ -d "$VBACKUP" ] || die "no backup at $VBACKUP (OCSAFE/OCGOP hold the stock kext; plist there may differ)"
  vgate ""
  vswap "$VBACKUP" "$VSTOCK_SHA"; vstatus ;;
*) die "status | core | audio 1|2|3|off | vhda-kext | vhda-gate 1|2|3|off | vhda-rollback" ;;
esac
