#!/bin/zsh
# capture-a2dp.sh <label>  -- read-only A2DP vs hands-free capture for AirPods (no sudo, changes nothing).
# Steps are prompted: connect AirPods, select them as Output (A2DP), a test sound plays,
# then you switch to hands-free (select AirPods as Input too), the sound plays again.
# Output: ./capture-<label>-<ts>/ (logs redacted: MACs and device names).
set -u
LABEL=${1:-run}
HERE=${0:A:h}
TS=$(date +%Y%m%d-%H%M%S)
OUT=$HERE/capture-$LABEL-$TS
mkdir -p $OUT
SND=/System/Library/Sounds/Glass.aiff
LOG=/usr/bin/log                       # 'log' may be shadowed by a shell function
redact() { perl -pe 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/<mac>/g; s/bangmaple[ _-]?\w*/<device>/gi'; }
mark() { echo "$(perl -MTime::HiRes=time -MPOSIX=strftime -e '$t=time; print strftime("%F %T",localtime $t).sprintf(".%03d",($t-int $t)*1000)') MARK $*" | tee -a $OUT/marks.txt; }
T0=$(date '+%Y-%m-%d %H:%M:%S')

echo "== boot-args / kexts" > $OUT/env.txt
sw_vers >> $OUT/env.txt
sysctl -n kern.bootargs | tr ' ' '\n' | grep -E 'btlfx|btleadv|ibt' >> $OUT/env.txt
kextstat 2>/dev/null | grep -i -E 'blue|btle' | awk '{print $6,$7}' >> $OUT/env.txt
shasum -a 256 /Volumes/OCBOOT/EFI/*/Kexts/BlueToolFixup.kext/Contents/MacOS/BlueToolFixup 2>/dev/null | sed 's#/Volumes/OCBOOT/EFI/##' >> $OUT/env.txt
defaults read /Library/Preferences/com.apple.MobileBluetooth.debug 2>/dev/null >> $OUT/env.txt
$LOG show --last boot --predicate 'eventMessage CONTAINS "a2dpcheck"' --style compact 2>/dev/null | tail -5 >> $OUT/env.txt

mark "start $LABEL"
echo
echo "1) Put the AirPods in your ears, make sure they are connected."
echo "2) Control Center > Sound: choose the AirPods as OUTPUT. Input stays 'MacBook Microphone' (= A2DP)."
read "?Press Enter when done... "
system_profiler SPAudioDataType 2>/dev/null | redact > $OUT/audio-devices-a2dp.txt
mark "A2DP: playing test sound 3x"
for i in 1 2 3; do afplay -v 0.5 $SND; sleep 1; done
afplay -v 0.5 -t 6 /System/Library/Sounds/Submarine.aiff 2>/dev/null
read "?Did you HEAR the sounds in A2DP mode? [y/n] " A1; mark "A2DP heard=$A1"

echo
echo "3) Now switch to hands-free: Sound > INPUT = the AirPods (mic in use => HFP/SCO)."
read "?Press Enter when done... "
system_profiler SPAudioDataType 2>/dev/null | redact > $OUT/audio-devices-hfp.txt
mark "HFP: playing test sound 3x"
for i in 1 2 3; do afplay -v 0.5 $SND; sleep 1; done
read "?Did you HEAR the sounds in hands-free mode? [y/n] " A2; mark "HFP heard=$A2"

echo
echo "4) Set Input back to MacBook Microphone (back to A2DP)."
read "?Press Enter when done... "
mark "back to A2DP: playing"
for i in 1 2 3; do afplay -v 0.5 $SND; sleep 1; done
read "?Heard now? [y/n] " A3; mark "A2DP-again heard=$A3"
mark "end"
sleep 2

echo "Collecting logs (takes a minute)..."
$LOG show --start "$T0" --predicate 'process == "bluetoothd" OR process == "coreaudiod" OR process == "audioaccessoryd" OR process == "kernel"' \
  --style compact 2>/dev/null | redact > $OUT/full.log
grep -E 'Server.A2DP|Stack.AVDTP|Selected preferred codec|Codec:|read BT clock|Write in progress|packet flushed|SUSPEND|STREAMING|Handsfree\].*(SCO|Sco)|EnableSCO|DataErrorDetected|a2dpcheck|BTLEAdv|Coex\] Sending|Tipi' \
  $OUT/full.log | grep -v 'Returning latency' > $OUT/a2dp-summary.log
{
  echo "answers: a2dp=$A1 hfp=$A2 a2dp_again=$A3"
  echo "Failed to read BT clock: $(grep -c 'Failed to read BT clock' $OUT/full.log)"
  echo "AVDTP OPEN->STREAMING:   $(grep -c 'OPEN -> STREAMING' $OUT/full.log)"
  echo "remote SUSPEND (AirPods): $(grep -c 'Received SUSPEND - COMMAND' $OUT/full.log)"
  echo "L2CAP write stalls:      $(grep -c 'Write in progress' $OUT/full.log)"
  echo "A2DP packets flushed:    $(grep -c 'A2DP packet flushed' $OUT/full.log)"
  echo "codec:"; grep -o 'Selected preferred codec [A-Z_]*' $OUT/full.log | sort | uniq -c
  echo "a2dpcheck kernel lines:"; grep -c 'a2dpcheck' $OUT/full.log
} | tee $OUT/verdict.txt
echo "Saved in $OUT"
