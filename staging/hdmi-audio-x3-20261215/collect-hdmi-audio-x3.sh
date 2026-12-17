#!/bin/zsh
# Read-only snapshot after each hdmi-audio-x3 test boot. No sudo, no nvram writes, writes only into OUT.
#   zsh collect-hdmi-audio-x3.sh [label]   -> ~/hackintosh/usb/hdmi-audio-x3-20261215/hw-test-<date>-<label>/
HERE=${0:A:h}; L=${1:-boot}; OUT=$HERE/hw-test-$(date +%m%d-%H%M)-$L; mkdir -p $OUT
T=$HOME/hackintosh/usb/hdmi-audio-20261215/tools   # vhda-getdump (VoodooHDA message buffer), xeregread (XeNative sel 18)
{ echo "core sha: $(shasum -a 256 /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16)"
  echo "boottime: $(sysctl -n kern.boottime)"
  for p in OC OCXE; do echo "VoodooHDA $p: $(shasum -a 256 /Volumes/OCBOOT/EFI/$p/Kexts/VoodooHDA_BL.kext/Contents/MacOS/VoodooHDA_BL 2>/dev/null | cut -c1-16)"; done
  echo "vhda gate (running boot-args): $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(vhda-lateprobe=|-vhdalateprobe)' || echo none)"
  for k in xegfx-disp-kms xegfx-disp-ext xegfx-disp-extend xegfx-disp-audio; do v=$(nvram $k 2>/dev/null | cut -f2); echo "$k: ${v:-absent}"; done
  ioreg -w0 -l | grep -E '"XeGfx(Kms|Ext|Extend|Audio)Level"' | sed 's/^[ |]*//' | sort -u
} > $OUT/summary.txt 2>&1
# PWR_WELL_CTL1/2, AUD_CHICKENBIT, AUD_FREQ_CNTRL, AUD_PIN_BUF_CTL, AUD_PIN_ELD_CP_VLD, AUD_CFG A/B, AUD_DIP_ELD_CTRL A/B,
# AUD_M_CTS A/B, AUD_TS_CDCLK M/N, CDCLK_CTL, AUD_CONFIG_BE, TRANS_DDI_FUNC_CTL A/B
$T/xeregread 45400 45404 65f10 65900 48414 650c0 65000 65100 650b4 651b4 65028 65128 65ea0 65ea4 46000 65ef0 60400 61400 > $OUT/xeregs.txt 2>&1
$T/vhda-getdump > $OUT/vhda-msgbuffer.txt 2>&1
grep -E 'Probing codec|HDA Codec ID|HDMI|Intel|late' $OUT/vhda-msgbuffer.txt > $OUT/vhda-codecs.txt
/usr/bin/log show --last boot --style compact --predicate 'eventMessage CONTAINS "XEGFX_DISP: audio" OR eventMessage CONTAINS "display audio armed" OR eventMessage CONTAINS "X3 extend" OR eventMessage CONTAINS "X1 commit" OR eventMessage CONTAINS "X3 set_mode"' > $OUT/xegfx-audio-log.txt 2>&1
/usr/bin/log show --last boot --style compact --predicate 'eventMessage CONTAINS "VoodooHDA HDMI" OR eventMessage CONTAINS "VoodooHDA DBG: HDMI" OR eventMessage CONTAINS "VoodooHDA DBG: channelStart HDMI"' > $OUT/vhda-hdmi-log.txt 2>&1
ioreg -w0 -r -c VoodooHDAEngine -l | grep -E 'IOAudioEngineDescription|GlobalUniqueID|IOAudioEngineState' > $OUT/vhda-engines.txt 2>&1
system_profiler SPAudioDataType > $OUT/spaudio.txt 2>&1
ioreg -rw0 -c VoodooHDADevice -k VoodooHDA-HDMI | grep VoodooHDA-HDMI | tr ';' '\n' > $OUT/vhda-hdmi-state.txt 2>&1   # x3b: per-slot pin/entry/sense/active/name
ioreg -rw0 -c VoodooHDADevice -k VoodooHDA-Analog | grep VoodooHDA-Analog | tr ";" "\n" > $OUT/vhda-analog-state.txt 2>&1
cat $OUT/summary.txt; echo; cat $OUT/xeregs.txt; echo; cat $OUT/vhda-codecs.txt | head -20; echo
grep -E "audio:|armed|X3 extend|X1 commit" $OUT/xegfx-audio-log.txt | cut -c1-300 | tail -14; echo
grep -E "late|relink|resume|device entry|HDMI engine|channelStart" $OUT/vhda-hdmi-log.txt | cut -c1-240 | tail -16
echo; grep -E "^ {8}[A-Za-z]|Transport|Output Source|Default Output" $OUT/spaudio.txt | head -20
echo; cat $OUT/vhda-hdmi-state.txt
echo "saved: $OUT"
