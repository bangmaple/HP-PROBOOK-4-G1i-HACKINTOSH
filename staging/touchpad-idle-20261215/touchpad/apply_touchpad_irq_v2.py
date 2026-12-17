#!/usr/bin/env python3
"""Touchpad GPIO-interrupt test steps for one OpenCore profile (default EFI/OCXE). Idempotent.

  --step 1   touchpad (I2C0 TPD0 SYNA3135) in GPIO interrupt mode, touchscreen (I2C1 TPL0 ELAN2513) kept
             in polling: drop boot-arg -vi2c-force-polling, add DeviceProperties
             PciRoot(0x0)/Pci(0x15,0x1) force-polling (VoodooI2C reads it from the I2C1 PCI device).
  --step 2   both in interrupt mode: as step 1 but without the I2C1 force-polling property.
  --guard    also swap VoodooI2C.kext/Contents/PlugIns/VoodooGPIO.kext for the staged 1.1.1 build
             (Honor 9d6667dc code + irq statistics + storm guard) and add boot-arg -vgpioguard.
             Without --guard the installed Honor VoodooGPIO (9d6667dc) is used unchanged.
  --off      back to the pre-test state: -vi2c-force-polling, no -vgpioguard, no force-polling
             property, Honor VoodooGPIO 9d6667dc restored.

v2 (touchpad-idle-20261215): xnu keeps only the first 1023 bytes of boot-args (live: NVRAM 1070 B,
kern.bootargs 1023 B, the tail "...-itlawdlfilterwin -itlawdlfilterroc itlawdlboost=160" is already lost).
v1 appended -vgpioguard at the END, so the guard would never have been armed. v2 inserts it right after
the first token and prints which tokens fall past the 1023-byte limit before/after the edit.

Usage: python3 -I apply_touchpad_irq_v2.py <ESP root> [--variant OCXE] (--step 1|2 [--guard] | --off)
                                        [--backup-dir DIR] [--dry-run]
Writes a config backup first (default ~/hackintosh/backups), then runs ocvalidate.
"""
import argparse, hashlib, os, plistlib, shutil, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
I2C1 = 'PciRoot(0x0)/Pci(0x15,0x1)'
GPIO_REL = 'Kexts/VoodooI2C.kext/Contents/PlugIns/VoodooGPIO.kext'
NEW_GPIO = os.path.join(HERE, 'kexts', 'VoodooI2C.kext', 'Contents', 'PlugIns', 'VoodooGPIO.kext')
HONOR_GPIO = os.path.join(HERE, 'installed-backup', 'VoodooGPIO.kext-honor-9d6667dc')
SHA_HONOR = '9d6667dc19b18a58de4a407f3790bfe5b56c3a21d90d92175c6dad422ba5e1eb'
SHA_NEW = '4adf87a39771ebe50c04bebfcb82aca3cb457d9188c87bccf84aa0d91e26a06b'
OCVALIDATE = os.path.expanduser('~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate')


def sha(kext):
    p = os.path.join(kext, 'Contents', 'MacOS', 'VoodooGPIO')
    return hashlib.sha256(open(p, 'rb').read()).hexdigest() if os.path.isfile(p) else None


KMAX = 1023  # xnu BOOT_LINE_LENGTH 1024 incl. NUL


def visible(tokens):
    """tokens the kernel actually sees (a token cut in half counts as lost)."""
    out, n = [], 0
    for t in tokens:
        n2 = n + (1 if out else 0) + len(t)
        if n2 > KMAX:
            break
        out.append(t)
        n = n2
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('root')
    ap.add_argument('--variant', default='OCXE')
    ap.add_argument('--step', type=int, choices=(1, 2))
    ap.add_argument('--guard', action='store_true')
    ap.add_argument('--off', action='store_true')
    ap.add_argument('--backup-dir', default=os.path.expanduser('~/hackintosh/backups'))
    ap.add_argument('--dry-run', action='store_true')
    a = ap.parse_args()
    if bool(a.step) == a.off:
        sys.exit('give exactly one of --step 1|2 or --off')
    if a.variant in ('OCSAFE', 'OCGOP'):
        sys.exit('refusing to edit a recovery profile')

    d = os.path.join(a.root, 'EFI', a.variant)
    cfgp = os.path.join(d, 'config.plist')
    gpio = os.path.join(d, GPIO_REL)
    for p, want in ((NEW_GPIO, SHA_NEW), (HONOR_GPIO, SHA_HONOR)):
        if sha(p) != want:
            sys.exit(f'staged kext hash mismatch: {p}')
    cur = sha(gpio)
    if cur not in (SHA_HONOR, SHA_NEW):
        sys.exit(f'{gpio}: unexpected VoodooGPIO sha256 {cur}; not touching it')

    c = plistlib.load(open(cfgp, 'rb'))
    nv = c['NVRAM']['Add'][NV]
    if 'boot-args' not in c['NVRAM']['Delete'].get(NV, []):
        sys.exit('boot-args missing from NVRAM->Delete; edits would not apply')
    ba = nv['boot-args'].split()
    orig_ba = list(ba)
    ba = [x for x in ba if x not in ('-vi2c-force-polling', '-vgpioguard')]
    dp = c['DeviceProperties']['Add']
    want_gpio = SHA_HONOR

    if a.off:
        # put it back where the shipped config has it (after itlwm_he=1) so --off round-trips exactly
        at = ba.index('itlwm_he=1') + 1 if 'itlwm_he=1' in ba else len(ba)
        ba.insert(at, '-vi2c-force-polling')
        if I2C1 in dp:
            dp[I2C1].pop('force-polling', None)
            if not dp[I2C1]:
                del dp[I2C1]
    else:
        if a.step == 1:
            dp.setdefault(I2C1, {})['force-polling'] = b'\x01\x00\x00\x00'
        elif I2C1 in dp:
            dp[I2C1].pop('force-polling', None)
            if not dp[I2C1]:
                del dp[I2C1]
        if a.guard:
            ba.insert(1, '-vgpioguard')
            want_gpio = SHA_NEW
    nv['boot-args'] = ' '.join(ba)
    lost_before = orig_ba[len(visible(orig_ba)):]
    lost_after = ba[len(visible(ba)):]
    print(f'  boot-args length {len(" ".join(orig_ba))} -> {len(nv["boot-args"])} (kernel keeps {KMAX})')
    print(f'  tokens past the limit before: {" ".join(lost_before) or "none"}')
    print(f'  tokens past the limit after:  {" ".join(lost_after) or "none"}')
    if a.guard and '-vgpioguard' not in visible(ba):
        sys.exit('-vgpioguard would be truncated by the kernel; not writing')

    state = 'off (polling)' if a.off else f'step {a.step}{" + guard" if a.guard else ""}'
    print(f'{a.variant}: {state}')
    print(f'  boot-args: ...{" ".join(t for t in ba if "i2c" in t or "gpio" in t) or "(no i2c/gpio tokens)"}')
    print(f'  I2C1 force-polling: {"yes" if "force-polling" in dp.get(I2C1, {}) else "no"}')
    print(f'  VoodooGPIO: {cur[:8]} -> {want_gpio[:8]}')
    if a.dry_run:
        return

    os.makedirs(a.backup_dir, exist_ok=True)
    ts = time.strftime('%Y%m%d-%H%M%S') + '-%06d' % (time.time_ns() // 1000 % 1000000)
    bk = os.path.join(a.backup_dir, f'config-{a.variant}-pre-touchpad-irq-{ts}.plist')
    shutil.copy2(cfgp, bk)
    print(f'  config backup: {bk}')
    if cur != want_gpio:
        src = NEW_GPIO if want_gpio == SHA_NEW else HONOR_GPIO
        shutil.rmtree(gpio)
        shutil.copytree(src, gpio)
        if sha(gpio) != want_gpio:
            sys.exit('VoodooGPIO copy verification failed; restore from installed-backup by hand')
    with open(cfgp, 'wb') as f:
        plistlib.dump(c, f, sort_keys=False)
    if os.path.exists(OCVALIDATE):
        r = subprocess.run([OCVALIDATE, cfgp], capture_output=True, text=True)
        print('  ocvalidate:', (r.stdout.strip().splitlines() or ['?'])[-1])


if __name__ == '__main__':
    main()
