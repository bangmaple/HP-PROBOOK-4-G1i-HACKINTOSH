#!/bin/zsh
# Guided, read-only capture for "headphone plugged + switching outputs -> speaker and headphone both silent".
# No sudo, no nvram, no installs. Writes only into ./hp-switch-<date>/ next to this script.
#   zsh capture-hp-switch.sh            (works on x3k aaf007d6 and on x3l; run it on the build you want to test)
# Each step: you do one thing, the script waits, plays Glass.aiff on the current default output, asks if you heard it,
# and snapshots: CoreAudio devices/default/data source/volume/mute (tools/caquery), the VoodooHDA output AND
# headset-mic engines' IOAudio controls (volume/mute/selector values), VoodooHDA-Analog (pin ctl, amp, EAPD, DAC
# stream, coefs), VoodooHDA-HDMI, engine state, VoodooHDA message buffer tail, coreaudiod/kernel log since last step.
HERE=${0:A:h}; OUT=$HERE/hp-switch-$(date +%m%d-%H%M); mkdir -p $OUT
CAQ=$HERE/tools/caquery
GETDUMP=$HOME/hackintosh/usb/hdmi-audio-20261215/tools/vhda-getdump
redact() { sed -E -e "s/[A-Za-z0-9_.-]+(’|')s (AirPods|iPhone|iPad|Mac)/<user>\1s \2/g" -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/<mac>/g'; }
N=0; LAST=$(date '+%Y-%m-%d %H:%M:%S')
snap() {  # snap <label>
  N=$((N+1)); local f=$OUT/$(printf %02d $N)-$1
  mkdir -p $f
  $CAQ 2>&1 | redact > $f/coreaudio.txt
  ioreg -l -w0 -r -c VoodooHDAEngine -d 3 | grep -E 'VoodooHDAEngine  <|IOAudio(Level|Toggle|Selector)Control  <|"IOAudioControlValue"|"IOAudioControlChannelID"|"IOAudioControlSubType"|"IOAudioSelectorControlAvailableSelections"|IOAudioEngine(Description|State|IsHidden|NumActiveUserClients)"' > $f/engines-controls.txt
  ioreg -rw0 -c VoodooHDADevice -k VoodooHDA-Analog | grep '"VoodooHDA-Analog"' | tr ';' '\n' > $f/analog.txt
  ioreg -rw0 -c VoodooHDADevice -k VoodooHDA-HDMI | grep '"VoodooHDA-HDMI"' | tr ';' '\n' > $f/hdmi.txt
  [ -x $GETDUMP ] && $GETDUMP 2>&1 | tail -150 > $f/vhda-msgbuffer-tail.txt
  /usr/bin/log show --start "$LAST" --style compact --predicate '(process == "kernel" AND eventMessage CONTAINS "VoodooHDA") OR (process == "coreaudiod" AND (eventMessage CONTAINS[c] "VoodooHDA" OR eventMessage CONTAINS "DefaultDevice" OR eventMessage CONTAINS[c] "mute" OR eventMessage CONTAINS[c] "volume" OR eventMessage CONTAINS[c] "datasource"))' 2>/dev/null | grep -v audioanalytics | cut -c1-400 | redact > $f/log.txt
  LAST=$(date '+%Y-%m-%d %H:%M:%S')
  echo "  snapshot $f"
  grep -E 'DEFAULT OUT|datasource|out:' $f/coreaudio.txt | head -8 | sed 's/^/    /'
  sed -n 2,3p $f/analog.txt | cut -c1-200 | sed 's/^/    /'
}
ask() {  # ask <step label> <instruction>
  echo; echo "=== STEP $(($N+1)): $2"; echo -n "    press Return when done (wait ~12 s after plugging/unplugging) ... "; read _
  sleep 1
  echo "    playing Glass.aiff on the current default output ..."
  afplay /System/Library/Sounds/Glass.aiff; sleep 0.3; afplay /System/Library/Sounds/Glass.aiff
  echo -n "    heard it?  [y] speaker  [h] headphone  [b] both  [n] nothing : "; read heard
  echo "STEP $(($N+1)) $1: '$2' -> heard=$heard" >> $OUT/answers.txt
  snap $1
}
echo "Output: $OUT"
{ echo "VoodooHDA OC: $(shasum -a 256 /Volumes/OCBOOT/EFI/OC/Kexts/VoodooHDA_BL.kext/Contents/MacOS/VoodooHDA_BL 2>/dev/null | cut -c1-8)"
  echo "VoodooHDA OCXE: $(shasum -a 256 /Volumes/OCBOOT/EFI/OCXE/Kexts/VoodooHDA_BL.kext/Contents/MacOS/VoodooHDA_BL 2>/dev/null | cut -c1-8)"
  echo "vhda boot-args: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(vhda-|-vhda)' | tr '\n' ' ')"
  echo "loaded: $(kextstat -l -b org.voodoo.driver.VoodooHDA 2>/dev/null | awk '{print $6, $7}')"
  date; } > $OUT/summary.txt
cat $OUT/summary.txt
snap 00-baseline
[ -n "${SNAPONLY:-}" ] && exit 0
ask speaker-unplugged "Headphone UNPLUGGED. In Control Center > Sound select 'Internal Macbook Speaker'."
ask hp-plugged        "PLUG IN the headphone (keep it on). Do not touch the output selection."
ask hp-select-hp      "Select 'External Macbook Headphone' (or whatever the built-in entry is called now) in Control Center > Sound."
ask switch-away       "Switch to ANOTHER output the way you did when it broke (e.g. DELL / LG / AirPods)."
ask switch-back       "Switch back to 'External Macbook Headphone'."
ask switch-away-2     "Switch away again (same as before)."
ask switch-back-2     "Switch back to the built-in output again."
ask hp-unplugged      "UNPLUG the headphone. Select 'Internal Macbook Speaker' if it is not selected."
ask vol-nudge         "Move the output volume slider down and back up once (tests whether a volume change brings sound back)."
echo; echo "Done. Answers:"; cat $OUT/answers.txt
echo "Send/keep: $OUT"
