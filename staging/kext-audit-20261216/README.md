# Kext audit 2026-12-16 (S0ix / battery / stability) - our own and forked kexts

Nothing here is installed. Each folder has: kext, diff vs the installed source (installed sha reproduced byte-identically
first; Lilu kexts need SOURCE_DATE_EPOCH = original build date because Lilu embeds __DATE__), README (bug, evidence, fix,
risk, proven vs speculative, forks considered), install.sh (backup + copy into EFI/OCXE only + ocvalidate, no sudo),
rollback.sh, SHA256SUMS. Every kext loads from OpenCore Kernel->Add (OCXE/Kexts); none is in /Library/Extensions / Aux KC.
OC profile untouched (fallback).

| kext | installed | staged | change | default | kill switch |
|---|---|---|---|---|---|
| S0ixStandby | 0.10.5 7de4dae9 | 0.10.50 54446824 | 04 slower live timer + leeway; 05 non-boot CPUs halt->off before Deep Idle halt (S3-style); app: pmset-log cache | 04 on, 05 OFF | `-s0ixfasttimers`; 05 needs `-s0ixidleoff` |
| ThinkBookHWPFix | 1.1.8 83e34069 | 1.1.9 572fd742 | PL (30 s) + DC_PL4 (5 s) thread_calls stopped across sleep, DC 15 s unless applied on battery, battery svc cached; opt-in XCPM HWP takeover | quiesce on, takeover OFF | `-hphwpnosleepq`; takeover needs `hphwp_xcpmoff=1` |
| SMCHPSensors | 1.0.1 dfc0d401 | 1.0.2 7a8dd170 | 1 s timer runs only while its SMC keys are read | on | `-smchpalways` |
| IntelHybridCores | 0.5.1 e5835a8d | 0.5.2 7615ec9d | 5 s power-source poll only when hcpower auto mode is on | on | `-hcpwrpoll` |
| HPECWake | 1.2.0 b2267f41 | 1.2.1 8724c44b | replay drained EC queries _Q06/_Q09 after wake; cancel/wait own timer at sleep | on | `-hpecnoqreplay`, `-hpecnosleepgate` |
| ArlDmic | 1.0.0 7bc24c0f | 1.0.1 8ea06f34 | DSP/HDA power-state readout at sleep (ioreg ArlDmicDsp); opt-in DSP power-down | diag on, power-down OFF | `-arldmicnodiag`; `arldmicdspoff=1` |
| DeepIdleInputWake | 1.1.1 fdbd84ed | - | clean (no timers/polling), upstream has nothing newer | - | - |
| VoodooHDA_BL | x3k aaf007d6 | NOT-FOR-INSTALL 9aca80aa | handed to audio agent: x3 10 s codec poll never stopped at suspend, busy-waits up to 20 ms/verb with lock held when link is in reset (~5 s spin per tick in sleep); lock leak if resetController fails | - | - |

## Install order (one per OCXE boot; battery lid test + after-sleep-report.sh after each sleep-relevant one)
0. S0ixStandby app (`bash S0ixStandby/install.sh app`, no reboot) - or just quit the menu-bar app.
1. ThinkBookHWPFix 1.1.9 + `sleep-ticks.sh before/after` around a lid sleep (also run it once on 1.1.8 to prove the old timers fired in sleep).
2. SMCHPSensors 1.0.2 and IntelHybridCores 0.5.2 (low risk; may share one boot if needed).
3. S0ixStandby kext (patch 04 only active).
4. S0ixStandby `idleoff on` (patch 05, medium risk: hang at sleep/wake -> power button, boot without `-s0ixidleoff`). Main PC0 lead.
5. HPECWake 1.2.1 (test AC change during sleep).
6. ArlDmic 1.0.1, then `arldmicdspoff=1` only if ArlDmicDsp shows dsp=ON.
Later, separately: HWPFix `hphwp_xcpmoff=1` A/B (awake efficiency only).

## Biggest S0ix suspects outside these kexts (not touched)
- `-vi2c-force-polling` is live in kern.bootargs (touchpad + touchscreen polled; ~1730 kernel_task wakeups/s measured 12-15). Fix staged in usb/touchpad-idle-20261215.
- VoodooHDA poll during sleep (audio agent).
- USB idle: Thatisjigen/HybridPM kern_usbidle.cpp shows BT/camera without IOUSBHost idle policy keep xHCI polling (matches XHCI/USB2_PLL blockers).
