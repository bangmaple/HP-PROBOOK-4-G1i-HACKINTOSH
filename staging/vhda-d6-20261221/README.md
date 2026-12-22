# vhda-d6-20261221: VoodooHDA 3.7.5d6 (speaker silent until coreaudiod restart)

Symptom (12-21): the internal speaker went silent after the d5 install; codec state was identical to the known-good baseline
(pin 0x14 ctl 40, unmuted, EAPD 2, DAC 2 stream 1, amp 57), the HAL clock ran at 48 kHz, no driver errors.
`sudo killall coreaudiod` brought the sound back. So the cause was state in the engine, not the codec.

Root cause: the d4 internal-speaker stage (tranc/AppleAudioClip.cpp clipOutputSamples: 2x one-pole 150 Hz high-pass +
peak limiter) is recursive. One non-finite sample from a client (inf/NaN) makes mSpkHp/mSpkEnv NaN forever. NaN fails
every comparison, so the clamp passed it through and the float->int conversion gave the DAC silence. Only
performAudioEngineStart resets that state (an engine restart, e.g. coreaudiod restart). Not d5 itself; d5 only
coincided (d4 had the same flaw since 12-20).

Fix (src-patch/voodoohda-d6-vs-d5.patch): a bit-pattern finite test (vhdaFinite, -ffast-math safe). A non-finite input
counts as 0, non-finite filter/limiter state is reset at the start of every buffer, and the output clamp is NaN-safe.

Build: `bash build.sh out` (d5 chain + d6 patch). Version 3.7.5d6, binary sha in SHA256SUMS; codesign OK;
kmutil print-diagnostics: Dependencies OK (ownership lines only because the staged copy is not root-owned); same undefined
symbol count as d5.
Install: `sudo bash install-d6.sh install`, then reboot. Accepts installed d5 (49c8ccc6) + XeGfx 0.0.53-55, XeGfxDisplay
0.7.13, XeGfxAccel 0.1.31. Backup /var/db/hp-vhda-d6-20261221. Rollback: `sudo bash install-d6.sh rollback` (restores d5 and
the Aux KC taken just before d6, so accel 0.1.31 stays).
