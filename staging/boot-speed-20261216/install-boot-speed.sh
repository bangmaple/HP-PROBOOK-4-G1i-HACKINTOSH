#!/bin/bash
# install-boot-speed.sh: apply selected boot-speed items to BOTH OpenCore profiles (EFI/OC and EFI/OCXE), kept in sync.
#   bash install-boot-speed.sh status                 show the current value of every item in both profiles
#   bash install-boot-speed.sh nofilelog [timeout ...] apply items (one change per boot is best for measuring)
#   bash install-boot-speed.sh oclog                   undo nofilelog only (file logging back on, Target 65)
# Items:
#   nofilelog    Misc/Debug/Target 65 -> 17: OC log goes to the volatile UEFI variable instead of a file on the ESP
#                (read it in macOS: nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:boot-log). Saves ~1.3-2.4 s.
#   timeout      Misc/Boot/Timeout 5 -> 2 (picker still shown; only matters when nobody presses Enter, e.g. remote reboot).
#   nopicker     Misc/Boot/ShowPicker true -> false: boots the default (macOS) at once. Hold Esc or Option while OC
#                starts to get the picker (PollAppleHotKeys stays true). Windows: F9 firmware menu or hold Esc.
#   noverbose    remove "-v" from boot-args (keepsyms=1 debug=0x100 stay). Loses the on-screen boot text.
#   purge-oclogs move all but the newest 10 opencore-*.txt from the ESP root to ~/hackintosh/backups/oclogs-<ts>/
#                (ESP is ~100% full: 11 MiB free on 12-16; no time saving, keeps OC/kext installs from failing).
# No sudo needed (OCBOOT is user-writable). Backups: ~/hackintosh/backups/config-<P>-bootspeed-<ts>.plist.
# Rollback: bash rollback.sh  (restores the configs saved by the last run of this script).
set -euo pipefail
ESP=${ESP:-/Volumes/OCBOOT}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=$HOME/hackintosh/backups
[ $# -ge 1 ] || { sed -n '2,20p' "$0"; exit 1; }
[ -f "$ESP/EFI/OC/config.plist" ] && [ -f "$ESP/EFI/OCXE/config.plist" ] || { echo "OCBOOT not mounted at $ESP" >&2; exit 1; }
for it in "$@"; do case $it in status|nofilelog|oclog|timeout|nopicker|noverbose|purge-oclogs) ;; *) echo "unknown item: $it" >&2; exit 1;; esac; done
TS=$(date +%Y%m%d-%H%M%S); while [ -e "$BK/config-OC-bootspeed-$TS.plist" ]; do sleep 1; TS=$(date +%Y%m%d-%H%M%S); done

if [ "$1" = purge-oclogs ]; then
    mkdir -p "$BK/oclogs-$TS"
    ls -1 "$ESP"/opencore-*.txt 2>/dev/null | sort | sed -e :a -e '$d;N;2,10ba' -e 'P;D' | while read -r f; do mv "$f" "$BK/oclogs-$TS/"; done
    echo "moved $(ls "$BK/oclogs-$TS" | wc -l | tr -d ' ') logs to $BK/oclogs-$TS; ESP now: $(df -h "$ESP" | awk 'NR==2{print $4" free"}')"
    exit 0
fi

if [ "$1" != status ]; then
    mkdir -p "$BK"
    for P in OC OCXE; do cp -p "$ESP/EFI/$P/config.plist" "$BK/config-$P-bootspeed-$TS.plist"; done
    echo "$TS" > "$BK/boot-speed-last.txt"
    echo "backups: $BK/config-{OC,OCXE}-bootspeed-$TS.plist"
fi

python3 -I - "$ESP" "$@" <<'PY'
import sys, plistlib
esp, items = sys.argv[1], sys.argv[2:]
NV = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
KNOWN = {"status", "nofilelog", "oclog", "timeout", "nopicker", "noverbose"}
bad = [i for i in items if i not in KNOWN]
if bad: sys.exit("unknown item(s): %s" % " ".join(bad))
for P in ("OC", "OCXE"):
    path = "%s/EFI/%s/config.plist" % (esp, P)
    with open(path, "rb") as f: c = plistlib.load(f)
    dbg, boot = c["Misc"]["Debug"], c["Misc"]["Boot"]
    nva = c["NVRAM"]["Add"][NV]
    args = nva["boot-args"].split()
    for it in items:
        if it == "nofilelog": dbg["Target"] = 17          # 0x01 enable + 0x10 volatile UEFI variable, no 0x40 file
        elif it == "oclog":   dbg["Target"] = 65          # previous value: 0x01 + 0x40 file
        elif it == "timeout": boot["Timeout"] = 2
        elif it == "nopicker":
            boot["ShowPicker"] = False; boot["PollAppleHotKeys"] = True
        elif it == "noverbose": args = [a for a in args if a != "-v"]
    nva["boot-args"] = " ".join(args)
    dl = c["NVRAM"]["Delete"].setdefault(NV, [])
    if "boot-args" not in dl: dl.append("boot-args")
    if len(nva["boot-args"].encode()) >= 1015: sys.exit("%s: boot-args %d bytes >= 1015, refusing" % (P, len(nva["boot-args"])))
    print("%-4s Target=%s Timeout=%s ShowPicker=%s PollAppleHotKeys=%s -v=%s boot-args=%dB" % (P, dbg["Target"], boot["Timeout"],
          boot["ShowPicker"], boot["PollAppleHotKeys"], "-v" in args, len(nva["boot-args"])))
    if items != ["status"]:
        with open(path, "wb") as f: plistlib.dump(c, f, sort_keys=False)
PY
[ "$1" = status ] && exit 0

fail=0
for P in OC OCXE; do
    r=$("$OCV" "$ESP/EFI/$P/config.plist" 2>&1 | tail -1); echo "ocvalidate $P: $r"
    echo "$r" | grep -q 'No issues found' || fail=1
done
if [ $fail = 1 ]; then
    for P in OC OCXE; do cp -p "$BK/config-$P-bootspeed-$TS.plist" "$ESP/EFI/$P/config.plist"; done
    echo "ocvalidate failed: both configs restored from the backup" >&2; exit 1
fi
echo "done. Reboot, then: bash $(cd "$(dirname "$0")" && pwd)/boot-time.sh 2"
