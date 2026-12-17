#!/bin/zsh
# capture.sh v2 - find out what the HP MIC MUTE key (the F9 key without Fn) sends. Changes nothing permanent.
#   zsh capture.sh
# v1 problem: no 'sending key' line ever reached the unified log, not even for Return. The kernel log on this
# machine gets ~10,000 corecapture/IO80211 lines a minute (-itllog), and IOLog lines from other kexts
# (HPECWake, VoodooPS2) are missing from it too. v2 therefore:
#   * self-tests with normal keys first (a, s, d, Return must show up, otherwise the pipeline is broken),
#   * reads VoodooPS2's IOLog lines from the kernel message buffer (sudo dmesg, msgbuf=32 MB) as well as
#     from log stream,
#   * also records every key code macOS itself sees (bin/hpfnkeysd --keywatch; needs Input Monitoring
#     for Terminal) and every ACPI Notify (bin/acpinotify-watch).
# Output: capture-<time>/ in this folder; read summary.txt.
HERE="${0:A:h}"; BIN="$HERE/bin"
OUT="$HERE/capture-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT"
mark() { print -r -- "$(print -P '%D{%H:%M:%S.%.}') $*" | tee -a "$OUT/marks.log"; }

print "sudo is used for: reading the kernel message buffer (dmesg) and, if needed, LogScanCodes."
sudo -v || { print "sudo needed"; exit 1; }
SUDO=""
if ! "$BIN/ps2logscan" 1 >"$OUT/ps2logscan.txt" 2>&1; then SUDO=sudo; sudo "$BIN/ps2logscan" 1 >"$OUT/ps2logscan.txt" 2>&1; fi
cat "$OUT/ps2logscan.txt"

/usr/bin/log stream --style compact --predicate 'eventMessage CONTAINS "sending key"' > "$OUT/keys-logstream.log" 2>&1 &
P1=$!
"$BIN/acpinotify-watch" > "$OUT/acpi.log" 2>&1 &
P2=$!
"$BIN/hpfnkeysd" --keywatch > "$OUT/keywatch.log" 2>&1 &
P3=$!
cleanup() { kill $P1 $P2 $P3 2>/dev/null; $SUDO "$BIN/ps2logscan" 0 >/dev/null 2>&1 || true; }
trap cleanup EXIT INT TERM
sleep 2

print "\nStep 1 (self-test): type  a s d  and press Return."
mark "BEGIN selftest"; read -r _; mark "END selftest"
print "Step 2: press the MIC MUTE key (F9, WITHOUT Fn) 3 times, 1 s apart. Then press Return."
mark "BEGIN mic"; read -r _; mark "END mic"
print "Step 3: press Fn + F9 3 times. Then press Return."
mark "BEGIN fn+f9"; read -r _; mark "END fn+f9"
sleep 1
cleanup; trap - EXIT
sudo dmesg 2>/dev/null > "$OUT/dmesg-all.txt"
# LogScanCodes is 0 outside capture runs, so every 'sending key' line in the buffer comes from a capture
grep "sending key" "$OUT/dmesg-all.txt" | tail -400 > "$OUT/keys-dmesg.log"
rm -f "$OUT/dmesg-all.txt"   # keep only the VoodooPS2 lines

{
  print "== marks"; cat "$OUT/marks.log"
  print "\n== VoodooPS2 scan codes, kernel message buffer, in order (scan=adb; adb 80 = unmapped/dropped)"
  grep -o 'sending key [^ ]* [a-z]*' "$OUT/keys-dmesg.log" | awk '{print $3, $4}' | uniq -c
  print "\n== same from log stream: $(grep -c 'sending key' "$OUT/keys-logstream.log") lines"
  print "\n== key codes macOS saw (hpfnkeysd --keywatch; 'down' only)"
  grep -E "key code|system key|needs" "$OUT/keywatch.log" | grep -v " up$" | awk '{$1=$2=""; print}' | uniq -c
  print "\n== ACPI Notify seen"
  grep -v watching "$OUT/acpi.log" | awk '{print $2, $4}' | sort | uniq -c
  print "\n== verdict"
  ALL=$(cat "$OUT/keys-dmesg.log" "$OUT/keys-logstream.log")
  if print -r -- "$ALL" | grep -q 'sending key 1e='; then
    print "self-test: OK (the 'a' key was logged)"
    C=$(print -r -- "$ALL" | grep -o 'sending key e0[0-9a-f]*=80 down' | awk '{print $3}' | sort -u | tr '\n' ' ')
    if [ -n "$C" ]; then print "unmapped extended codes seen (mic-mute candidates): $C"
      print -r -- "$C" | grep -qE 'e001|e002' && print "-> covered by SSDT-HPFNKEYS.aml (e001/e002 -> F20)" \
        || print "-> not e001/e002: build a matching SSDT: python3 -I src/make-ssdt.py HPFNKEY src/SSDT-HPFNKEYS.dsl \"<code>=5a\" (see README)"
    else print "no unmapped extended code: the MIC key does not reach VoodooPS2 as an unknown PS/2 code (see keywatch/ACPI above)"; fi
  else
    print "self-test: FAILED - no scan codes logged anywhere (LogScanCodes not active?). Use the probe SSDT (README, plan B)."
  fi
} | tee "$OUT/summary.txt"
print "\nSaved in $OUT"
