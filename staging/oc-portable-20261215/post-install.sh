#!/bin/bash
# HP ProBook 4 G1i 14 hackintosh - restore every macOS-side piece that OpenCore cannot inject, in one run.
# Idempotent: re-running changes only what differs. No secrets/serials: identity lives only in config.plist.
#
#   sudo bash post-install.sh                 install / repair everything from the payload
#   bash post-install.sh --dry-run            show what would change (no root needed, nothing written)
#   bash post-install.sh --status             read-only health check (no root needed)
#   sudo bash post-install.sh --uninstall     undo the last run (restore what it replaced, remove what it added)
#   sudo bash post-install.sh --uninstall --all   remove the whole stack listed in lib/manifest.txt
#
# Options: --payload DIR   folder with payload.tar.gz [+ spvcache.tar.gz, payload.sha256]
#          --oc-core       XeGfx core + XeNative come from OpenCore (efi-stage xe-core): keep them OUT of
#                          /Library/Extensions and the Aux KC (removes existing copies)
#          --no-auxkc      never rebuild the Auxiliary KC (you run kmutil yourself)
#          --no-pmset      leave power settings alone      --no-spvcache  skip the warm shader cache
#          --no-selfheal   do not install the boot-time Aux KC check daemon
#          --force-build   allow a macOS build other than 25G342 (kexts/userland were built for 25G342)
#          --only-missing  repair mode: add what is absent, never replace an existing file (safe on a running
#                          system whose kexts/userland are newer than the payload snapshot)
#          --yes           no confirmation prompt (uninstall)
# Internal: --selfheal (boot daemon), --firstboot (package route, see README)
#
# Never: rebuilds BootKernelExtensions.kc, writes NVRAM, touches OCBOOT/config.plist, reads debug.arlhwp.*.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/libexec
umask 022

SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
SELF_DIR="$(dirname "$SELF")"
MANIFEST="$SELF_DIR/lib/manifest.txt"
HOMEDIR="/Library/Application Support/HPPortable"
STATE=/var/db/hp-oc-portable
LOG=/var/log/hp-oc-portable.log
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
WANT_BUILD=25G342
TS="$(date +%Y%m%d-%H%M%S)"

MODE=install; DRY=0; PAYLOAD=""; OC_CORE=0; NO_AUX=0; NO_PMSET=0; NO_SPV=0; NO_SELFHEAL=0; FORCE_BUILD=0; YES=0; ALL=0; ONLY_MISSING=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1;; --status) MODE=status;; --uninstall) MODE=uninstall;; --all) ALL=1;;
    --selfheal) MODE=selfheal;; --firstboot) MODE=firstboot;;
    --payload) PAYLOAD="$2"; shift;; --oc-core) OC_CORE=1;; --no-auxkc) NO_AUX=1;; --no-pmset) NO_PMSET=1;;
    --no-spvcache) NO_SPV=1;; --no-selfheal) NO_SELFHEAL=1;; --force-build) FORCE_BUILD=1;; --yes) YES=1;; --only-missing) ONLY_MISSING=1;;
    -h|--help) sed -n 2,24p "$SELF"; exit 0;;
    *) echo "unknown option: $1" >&2; exit 2;;
  esac; shift
done
[ "$MODE" = firstboot ] && YES=1
[ -f "$STATE/oc-core" ] && [ "$MODE" != install ] && OC_CORE=1

say()  { echo "$*"; [ "$DRY" = 1 ] || [ "$(id -u)" != 0 ] || echo "[$(date '+%F %T')] $*" >> "$LOG"; }
warn() { say "WARN: $*" >&2; }
die()  { say "ERROR: $*" >&2; exit 1; }
act()  { if [ "$DRY" = 1 ]; then echo "  would: $*"; else "$@"; fi; }
need_root() { [ "$DRY" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo (or --dry-run / --status)"; }

# Per-user items (manifest paths starting with ~/) go to the sudo user's home, or the console user's.
TUSER="${SUDO_USER:-$(stat -f %Su /dev/console 2>/dev/null)}"; case "$TUSER" in ''|root|_*) TUSER="";; esac
UHOME=""; [ -n "$TUSER" ] && UHOME="$(dscl . -read "/Users/$TUSER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
manifest() {   # prints "kind<TAB>path" lines (~/ resolved to $UHOME; skipped when there is no target user)
  [ -f "$MANIFEST" ] || die "missing $MANIFEST"
  local p
  while IFS= read -r l; do
    case "$l" in ''|'#'*) continue;; esac
    p="${l#* }"
    case "$p" in "~/"*) [ -n "$UHOME" ] || continue; p="$UHOME/${p#\~/}";; esac
    printf '%s\t%s\n' "${l%% *}" "$p"
  done < "$MANIFEST"
}
kext_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null; }
aux_ids() { [ -f "$AUX" ] && kmutil inspect -A "$AUX" 2>/dev/null | awk 'NF>=2 && $1 ~ /\./ {print $1}' || true; }
expected_aux_ids() {   # bundle ids of manifest kexts that should be in the Aux KC
  manifest | while IFS="$(printf '\t')" read -r kind p; do
    case "$kind" in auxkext) ;; ockext) [ "$OC_CORE" = 1 ] && continue;; *) continue;; esac
    [ -d "$p" ] && kext_id "$p"
  done
}
missing_aux_ids() { local have; have="$(aux_ids)"; expected_aux_ids | while read -r id; do
  echo "$have" | grep -qx "$id" || echo "$id"; done; }

rebuild_aux() {   # identical to usb/arc-xegfx/install-video-system.sh rebuild_aux (Aux KC only)
  if [ "$NO_AUX" = 1 ]; then warn "--no-auxkc: Aux KC NOT rebuilt - run kmutil yourself"; return 0; fi
  say "Rebuilding the Auxiliary KC (BootKernelExtensions.kc is never touched)"
  [ "$DRY" = 1 ] && { echo "  would: kmutil create -n aux ... --repository /Library/Extensions -A /private/tmp/AuxKC.new -z"; return 0; }
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  local have id miss=0; have="$(kmutil inspect -A /private/tmp/AuxKC.new 2>/dev/null | awk '{print $1}')"
  for id in $(expected_aux_ids); do echo "$have" | grep -qx "$id" || { warn "new Aux KC lacks $id"; miss=1; }; done
  [ "$miss" = 0 ] || die "new Aux KC incomplete - old one kept (/private/tmp/AuxKC.new left for inspection)"
  [ -f "$AUX" ] && [ -n "${BK:-}" ] && ditto --noextattr "$AUX" "$BK/AuxiliaryKernelExtensions.kc"
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; rm -f /private/tmp/AuxKC.new
  say "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
  mkdir -p "$STATE"; echo "$(sw_vers -buildVersion)" > "$STATE/auxkc-build"
  REBOOT=1
}

find_payload() {
  local c
  for c in "$PAYLOAD" "$SELF_DIR/payload" "$HOMEDIR/payload" /Volumes/image/oc-portable-20261215/payload \
           /Volumes/*/oc-portable*/payload "/Users/${SUDO_USER:-_none_}/hackintosh/usb/oc-portable-20261215/payload"; do
    [ -n "$c" ] && [ -f "$c/payload.tar.gz" ] && { echo "$c"; return 0; }
  done
  return 1
}

preflight() {
  local b; b="$(sw_vers -buildVersion)"
  if [ "$b" != "$WANT_BUILD" ]; then
    [ "$FORCE_BUILD" = 1 ] && warn "macOS build $b (payload built on $WANT_BUILD) - continuing (--force-build)" \
      || die "macOS build $b, payload is for $WANT_BUILD. Re-run with --force-build only if you know the stack works on $b."
  fi
  local pci; pci="$(ioreg -rd1 -c IOPCIDevice)"   # capture first: grep -q under pipefail = SIGPIPE false negative
  case "$pci" in *'"device-id" = <517d0000>'*) ;; *) die "Arc 140T (8086:7D51) not found - wrong machine?";; esac
  local csr; csr="$(nvram csr-active-config 2>/dev/null | awk '{print $2}')"
  case "$csr" in C%0a%00%00|%43%0a%00%00) ;;
    *) warn "csr-active-config is '$csr', expected 0x0A43 (OpenCore NVRAM sets it). Writes to /Library/GPUBundles and unapproved kexts need bits 0x2 and 0x200.";;
  esac
}

# ---------------------------------------------------------------------------------------------- install
install_all() {
  need_root; preflight
  local P; P="$(find_payload)" || die "payload.tar.gz not found (use --payload DIR; see README 'Where the payload lives')"
  say "payload: $P"
  STAGE="$(mktemp -d /private/var/tmp/hp-ocp.XXXXXX)"; trap 'rm -rf "$STAGE"' EXIT
  tar -C "$STAGE" -xzf "$P/payload.tar.gz"
  if [ -f "$P/payload.sha256" ]; then
    ( cd "$STAGE" && shasum -a 256 -c -s "$P/payload.sha256" ) || die "payload checksum mismatch - nothing installed"
    say "payload checksums OK ($(wc -l < "$P/payload.sha256" | tr -d ' ') files)"
  else warn "no payload.sha256 next to the payload - integrity not verified"; fi

  BK="$STATE/backup-$TS"; REBOOT=0; local aux_changed=0 changed=0 tools_changed=0 kind p src
  act mkdir -p "$STATE" "$BK"
  [ "$DRY" = 1 ] || : > "$BK/installed.txt"
  [ "$DRY" = 1 ] || { [ "$OC_CORE" = 1 ] && touch "$STATE/oc-core" || rm -f "$STATE/oc-core"; }

  while IFS="$(printf '\t')" read -r kind p; do
    src="$STAGE$p"; case "$kind" in user*) src="$STAGE/home/${p#"$UHOME"/}";; esac
    if [ "$kind" = ockext ] && [ "$OC_CORE" = 1 ]; then
      if [ -e "$p" ]; then say "remove (now from OpenCore): $p"; act ditto --noextattr "$p" "$BK$p"; act rm -rf "$p"
        [ "$DRY" = 1 ] || printf 'removed\t%s\n' "$p" >> "$BK/installed.txt"; aux_changed=1; fi
      continue
    fi
    [ -e "$src" ] || { warn "not in payload, skipped: $p"; continue; }
    if [ -e "$p" ] && [ "$ONLY_MISSING" = 1 ]; then continue; fi
    if [ "$kind" = useragent ] && [ -e "$p" ]; then   # compare with the home path already rewritten
      sed -E "s#/Users/[^/<]+/#$UHOME/#g" "$src" | cmp -s - "$p" && continue
    elif [ -e "$p" ] && diff -rq -x '*.orig' "$src" "$p" >/dev/null 2>&1; then continue; fi
    changed=$((changed+1))
    if [ -e "$p" ]; then say "update: $p"; act mkdir -p "$BK$(dirname "$p")"; act ditto --noextattr "$p" "$BK$p"
      [ "$DRY" = 1 ] || printf 'replaced\t%s\n' "$p" >> "$BK/installed.txt"
    else say "add:    $p"; [ "$DRY" = 1 ] || printf 'added\t%s\n' "$p" >> "$BK/installed.txt"; fi
    case "$kind" in daemon) act launchctl bootout system "$p" 2>/dev/null || true;;
      useragent) act launchctl bootout "gui/$(id -u "$TUSER")" "$p" 2>/dev/null || true;; esac
    act mkdir -p "$(dirname "$p")"
    act rm -rf "$p"
    act ditto --noextattr --noqtn "$src" "$p"
    case "$kind" in
      user*) act chown -R "$TUSER:staff" "$p"; act chmod -R go-w "$p"
             # the plist names the build machine's home; point it at this user's
             [ "$kind" = useragent ] && act sed -i '' -E "s#/Users/[^/<]+/#$UHOME/#g" "$p" ;;
      *) act chown -R root:wheel "$p"; act chmod -R go-w "$p" ;;
    esac
    case "$kind" in auxkext|ockext) aux_changed=1;; esac
    case "$p" in /usr/local/bin/*) tools_changed=1;; esac
  done < <(manifest)

  # state files and cache dirs the daemons expect
  act mkdir -p /var/db/xegfx /Library/GPUBundles/xemtl/spvcache /Library/GPUBundles/xemtl/aircache
  act chmod 755 /var/db/xegfx
  [ -f /var/db/xegfx/brightness ] || act touch /var/db/xegfx/brightness
  act chmod 666 /var/db/xegfx/brightness            # xebrightkeys (user agent) saves the level here
  act chmod 1777 /Library/GPUBundles/xemtl/spvcache /Library/GPUBundles/xemtl/aircache
  if [ "$NO_SPV" = 0 ] && [ -f "$P/spvcache.tar.gz" ]; then
    local nspv; nspv=$(ls /Library/GPUBundles/xemtl/spvcache 2>/dev/null | wc -l | tr -d ' ')
    if [ "$nspv" -lt 100 ]; then say "warm shader cache from spvcache.tar.gz (non-destructive)"
      act tar -C /Library/GPUBundles/xemtl -xzkf "$P/spvcache.tar.gz" 2>/dev/null || true
      act chmod 1777 /Library/GPUBundles/xemtl/spvcache; fi
  fi

  # launchd jobs: (re)load what is installed but not running
  while IFS="$(printf '\t')" read -r kind p; do
    [ -f "$p" ] || [ "$DRY" = 1 ] || continue
    local label lp; lp="$p"; [ -f "$lp" ] || lp="$STAGE$p"; label="$(/usr/libexec/PlistBuddy -c 'Print :Label' "$lp" 2>/dev/null || true)"
    case "$kind" in
      daemon) launchctl print "system/$label" >/dev/null 2>&1 || { say "load daemon $label"; act launchctl bootstrap system "$p" || warn "bootstrap $label failed"; } ;;
      agent)  local uid; uid="$(stat -f %u /dev/console)"
              if [ "$MODE" != firstboot ] && [ "$uid" != 0 ]; then
                launchctl print "gui/$uid/$label" >/dev/null 2>&1 || { say "load agent $label for uid $uid"; act launchctl bootstrap "gui/$uid" "$p" || true; }
              fi ;;
      useragent) local tuid; tuid="$(id -u "$TUSER")"
              if [ "$MODE" != firstboot ] && [ "$(stat -f %u /dev/console)" = "$tuid" ]; then
                launchctl print "gui/$tuid/$label" >/dev/null 2>&1 || { say "load agent $label for $TUSER"; act launchctl bootstrap "gui/$tuid" "$p" || true; }
              fi ;;
    esac
  done < <(manifest)

  if [ "$tools_changed" = 1 ] && launchctl print system/org.hp.xegfx-tune >/dev/null 2>&1; then
    say "restart org.hp.xegfx-tune (its scripts changed)"; act launchctl kickstart -k system/org.hp.xegfx-tune || true; fi

  # system preferences (system-wide, no per-user data)
  act defaults write /Library/Preferences/com.apple.windowserver.plist DisplayResolutionEnabled -bool true   # HiDPI override
  act defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool false              # kexts are matched
  act defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool false  # to 25G342
  act defaults write /Library/Preferences/com.apple.commerce AutoUpdate -bool false

  if [ "$NO_PMSET" = 0 ]; then   # = install-tune.sh + sleep-mode.sh on; Low Power Mode stays OFF on battery (user rule)
    say "power settings (Deep Idle only, no hibernation; LPM off)"
    act pmset -a sleep 0 hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0 womp 0 ttyskeepawake 0 lidwake 1
    act pmset -b displaysleep 5; act pmset -c displaysleep 10
    act pmset -b lowpowermode 0; act pmset -c lowpowermode 0
    act pmset -a disablesleep 1      # org.hp.xegfx-tune re-enables sleep on XeGfx boots (flag /var/db/xegfx/sleep-enabled)
    act rm -f /var/vm/sleepimage
  fi

  # Aux KC: rebuild when kexts changed or the current Aux KC lacks one of them (e.g. after an OS update)
  local miss; miss="$(missing_aux_ids | tr '\n' ' ')"
  if [ "$aux_changed" = 1 ] || [ -n "$miss" ]; then
    [ -n "$miss" ] && say "Aux KC lacks: $miss"
    rebuild_aux
  else say "Aux KC already holds all XeGfx kexts"; fi

  [ "$NO_SELFHEAL" = 1 ] || install_selfheal
  say "done: $changed item(s) changed. Backup + undo list: $BK"
  say "Not restored on purpose: NVRAM opt-ins (xegfx-media-gt, xegfx-vt-oop, xegfx-disp-ext: unset = off),"
  say "  Accessibility/Input Monitoring approval for xebrightkeys and hpfnkeysd, RidgeKey fingerprint enrolment."
  [ -n "$UHOME" ] || warn "no target user (run with sudo from your account): fn-key and mic-LED agents NOT installed"
  [ "${REBOOT:-0}" = 1 ] && say ">>> Reboot (default 'OpenCore (HP macOS)' entry) to load the new Aux KC."
  return 0
}

install_selfheal() {
  local pl=/Library/LaunchDaemons/org.hp.oc-portable.selfheal.plist
  act mkdir -p "$HOMEDIR/lib"
  if [ "$SELF_DIR" != "$HOMEDIR" ]; then
    act install -o root -g wheel -m 755 "$SELF" "$HOMEDIR/post-install.sh"
    act install -o root -g wheel -m 644 "$MANIFEST" "$HOMEDIR/lib/manifest.txt"
  fi
  [ -f "$pl" ] && [ "$DRY" = 0 ] && launchctl print system/org.hp.oc-portable.selfheal >/dev/null 2>&1 && return 0
  say "install boot-time check org.hp.oc-portable.selfheal"
  [ "$DRY" = 1 ] && return 0
  cat > "$pl" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.oc-portable.selfheal</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$HOMEDIR/post-install.sh</string><string>--selfheal</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
  <key>ProcessType</key><string>Background</string>
</dict></plist>
EOF
  chown root:wheel "$pl"; chmod 644 "$pl"; plutil -lint -s "$pl"
  launchctl bootstrap system "$pl" 2>/dev/null || true
}

# ---------------------------------------------------------------------------------------------- selfheal
# Boot daemon: if the Aux KC lacks a kext that is in /Library/Extensions (OS update / reinstall that did not
# rebuild it), rebuild it ONCE per (macOS build, kext set) and leave a REBOOT-NEEDED marker. Never reboots.
selfheal() {
  [ "$(id -u)" = 0 ] || exit 0
  sleep 30                                   # let kernelmanagerd settle first
  local miss stamp key; miss="$(missing_aux_ids | tr '\n' ' ')"
  [ -z "$miss" ] && { rm -f "$STATE/REBOOT-NEEDED"; exit 0; }
  key="$(sw_vers -buildVersion) $(ls -d /Library/Extensions/*.kext | xargs -I{} sh -c 'shasum -a 256 "{}/Contents/Info.plist"' | shasum -a 256 | cut -c1-16)"
  stamp="$STATE/selfheal-done"
  [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$key" ] && { say "selfheal: Aux KC still lacks $miss (already tried for $key)"; exit 0; }
  say "selfheal: Aux KC lacks $miss - rebuilding"
  mkdir -p "$STATE"; echo "$key" > "$stamp"
  BK="$STATE/backup-selfheal-$TS"; mkdir -p "$BK"
  if rebuild_aux; then echo "$(date '+%F %T') Aux KC rebuilt by selfheal: reboot to load XeGfx" > "$STATE/REBOOT-NEEDED"; fi
}

# ---------------------------------------------------------------------------------------------- firstboot
# Package route: the pkg drops this kit into $HOMEDIR plus org.hp.oc-portable.firstboot. At the first boot
# this runs the normal install, removes the firstboot job, and (unless $HOMEDIR/no-auto-reboot exists)
# restarts once so the new Aux KC loads before Setup Assistant / login.
firstboot() {
  local fb=/Library/LaunchDaemons/org.hp.oc-portable.firstboot.plist
  sleep 20
  install_all || { say "firstboot: install failed - see $LOG"; rm -f "$fb"; exit 1; }
  rm -f "$fb"
  if [ "${REBOOT:-0}" = 1 ] && [ ! -f "$HOMEDIR/no-auto-reboot" ] && [ ! -f "$STATE/firstboot-rebooted" ]; then
    touch "$STATE/firstboot-rebooted"; say "firstboot: restarting once to load the Aux KC"
    shutdown -r +1 "hp-oc-portable: restart to load the graphics stack" || true
  fi
  launchctl bootout system/org.hp.oc-portable.firstboot 2>/dev/null || true
}

# ---------------------------------------------------------------------------------------------- uninstall
uninstall() {
  need_root
  local last kind p act_ aux=0
  last="$(ls -d "$STATE"/backup-2* 2>/dev/null | tail -1 || true)"
  if [ "$YES" = 0 ] && [ "$DRY" = 0 ]; then
    echo "This will $( [ "$ALL" = 1 ] && echo 'remove the WHOLE stack in lib/manifest.txt' || echo "undo the last run (${last:-none})")."
    echo "Afterwards boot 'OpenCore GOP' (EFI/OCGOP): the default entry needs the XeGfx stack for a desktop."
    read -r -p "Type yes to continue: " a; [ "$a" = yes ] || exit 1
  fi
  if [ "$ALL" = 1 ]; then
    while IFS="$(printf '\t')" read -r kind p; do
      [ -e "$p" ] || continue
      case "$kind" in daemon) act launchctl bootout system "$p" 2>/dev/null || true;;
        agent) act launchctl bootout "gui/$(stat -f %u /dev/console)" "$p" 2>/dev/null || true;;
        useragent) act launchctl bootout "gui/$(id -u "$TUSER")" "$p" 2>/dev/null || true;;
        auxkext|ockext) aux=1;; esac
      say "remove: $p"; act rm -rf "$p"
    done < <(manifest)
  else
    [ -n "$last" ] && [ -f "$last/installed.txt" ] || die "no previous run recorded in $STATE"
    while IFS="$(printf '\t')" read -r act_ p; do
      case "$p" in /Library/Extensions/*) aux=1;; esac
      case "$p" in /Library/LaunchDaemons/*) act launchctl bootout system "$p" 2>/dev/null || true;; esac
      case "$act_" in
        added)            say "remove:  $p"; act rm -rf "$p";;
        replaced|removed) say "restore: $p"; act rm -rf "$p"; act ditto --noextattr "$last$p" "$p"
                          case "$p" in /Library/LaunchDaemons/*) act launchctl bootstrap system "$p" || true;; esac;;
      esac
    done < "$last/installed.txt"
  fi
  act launchctl bootout system/org.hp.oc-portable.selfheal 2>/dev/null || true
  act rm -f /Library/LaunchDaemons/org.hp.oc-portable.selfheal.plist /Library/LaunchDaemons/org.hp.oc-portable.firstboot.plist
  act rm -f "$STATE/oc-core"
  if [ "$aux" = 1 ]; then
    BK="$STATE/backup-uninstall-$TS"; act mkdir -p "$BK"; OC_CORE=0; rebuild_aux
  fi
  say "uninstall done. Power settings and system preferences were left as they are."
}

# ---------------------------------------------------------------------------------------------- status
status() {
  echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), payload built for $WANT_BUILD"
  echo "payload: $(find_payload || echo 'NOT FOUND')"
  echo "mode: $( [ "$OC_CORE" = 1 ] && echo 'XeGfx core + XeNative from OpenCore' || echo 'all six XeGfx kexts in the Aux KC')"
  local kind p n=0 bad=0
  while IFS="$(printf '\t')" read -r kind p; do
    n=$((n+1))
    if [ "$kind" = ockext ] && [ "$OC_CORE" = 1 ]; then [ -e "$p" ] && { echo "  SHOULD BE ABSENT: $p"; bad=$((bad+1)); }; continue; fi
    [ -e "$p" ] || { echo "  missing: $p"; bad=$((bad+1)); }
  done < <(manifest)
  echo "manifest: $n items, $bad problem(s)"
  local miss; miss="$(missing_aux_ids | tr '\n' ' ')"
  [ -z "$miss" ] && echo "Aux KC: holds all expected XeGfx kexts" || echo "Aux KC: MISSING $miss"
  echo "loaded third-party graphics kexts:"; kmutil showloaded --list-only 2>/dev/null | awk '/XeGfx|XeNative/{print "  "$6, $7, ($3 ~ /^0xffffff80/ ? "(Boot KC / OpenCore)" : "(Aux KC)")}'
  for l in org.hp.xegfx-tune org.xenative.stride com.thinkbook.arldmicd org.hp.oc-portable.selfheal; do
    launchctl print "system/$l" >/dev/null 2>&1 && echo "  daemon $l: loaded" || echo "  daemon $l: not loaded (or not root)"; done
  [ -f "$STATE/REBOOT-NEEDED" ] && echo "REBOOT NEEDED: $(cat "$STATE/REBOOT-NEEDED")"
  return 0
}

case "$MODE" in
  install) install_all ;;
  status) status ;;
  uninstall) uninstall ;;
  selfheal) selfheal ;;
  firstboot) firstboot ;;
esac
