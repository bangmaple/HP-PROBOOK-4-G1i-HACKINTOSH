#!/bin/zsh
# Read-only snapshot for the HDMI-audio test boots. No sudo, no writes outside OUT, no nvram writes.
#   zsh collect-hdmi-audio.sh [label]     -> ~/hackintosh/usb/hdmi-audio-20261215/hw-test-<date>-<label>/
HERE=${0:A:h}; L=${1:-boot}; OUT=$HERE/hw-test-$(date +%m%d-%H%M)-$L; mkdir -p $OUT
{ echo "core sha: $(shasum -a 256 /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16)"
  echo "boottime: $(sysctl -n kern.boottime)"
  echo "VoodooHDA_BL sha (EFI/OC, the profile in use may differ): $(shasum -a 256 /Volumes/OCBOOT/EFI/OC/Kexts/VoodooHDA_BL.kext/Contents/MacOS/VoodooHDA_BL 2>/dev/null | cut -c1-16)"
  echo "vhda gate (boot-args): $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(vhda-lateprobe=|-vhdalateprobe)' || echo none)"
  for k in xegfx-disp-kms xegfx-disp-ext xegfx-disp-audio; do v=$(nvram $k 2>/dev/null | cut -f2); echo "$k: ${v:-absent}"; done
  ioreg -w0 -l | grep -E '"XeGfx(Kms|Ext|Audio)Level"' | sed 's/^[ |]*//' | sort -u
} > $OUT/summary.txt 2>&1
# display audio registers (BAR0 reads through XeNative selector 18):
# PWR_WELL_CTL1/2, AUD_CHICKENBIT, AUD_FREQ_CNTRL, AUD_PIN_BUF_CTL, AUD_PIN_ELD_CP_VLD, AUD_CFG A/B,
# AUD_DIP_ELD_CTRL A/B, AUD_M_CTS A/B, AUD_TS_CDCLK M/N, CDCLK_CTL, AUD_CONFIG_BE, TRANS_DDI_FUNC_CTL A/B
$HERE/tools/xeregread 45400 45404 65f10 65900 48414 650c0 65000 65100 650b4 651b4 65028 65128 65ea0 65ea4 46000 65ef0 60400 61400 > $OUT/xeregs.txt 2>&1
# VoodooHDA's own probe log: which HDA codecs answered at its start (codec #2 = Intel display codec 8086:281D)
$HERE/tools/vhda-getdump > $OUT/vhda-msgbuffer.txt 2>&1
grep -E 'Probing codec|HDA Codec ID|HDMI|Intel' $OUT/vhda-msgbuffer.txt > $OUT/vhda-codecs.txt
/usr/bin/log show --last boot --style compact --predicate 'eventMessage CONTAINS "XEGFX_DISP: audio" OR eventMessage CONTAINS "X1" OR eventMessage CONTAINS "display audio armed" OR eventMessage CONTAINS "XEGFX: pm:"' > $OUT/xegfx-audio-log.txt 2>&1
/usr/bin/log show --last boot --style compact --predicate 'eventMessage CONTAINS "VoodooHDA HDMI" OR eventMessage CONTAINS "VoodooHDA DBG: HDMI"' > $OUT/vhda-hdmi-log.txt 2>&1
ioreg -w0 -r -c VoodooHDAEngine -l | grep -E 'IOAudioEngineDescription|GlobalUniqueID' > $OUT/vhda-engines.txt 2>&1
system_profiler SPAudioDataType > $OUT/spaudio.txt 2>&1
cat $OUT/summary.txt; echo; cat $OUT/xeregs.txt; echo; cat $OUT/vhda-codecs.txt; echo; grep -E "audio:|X1 (commit|connector)|armed" $OUT/xegfx-audio-log.txt | tail -12
echo; grep -E "late|HDMI engine|setupIntelHdmi" $OUT/vhda-hdmi-log.txt | tail -12
echo "saved: $OUT"
