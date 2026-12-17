#!/usr/bin/env python3
"""acpi-opt-20261215: apply / revert the staged changes on a COPY of an
OpenCore config.plist. Never touches PlatformInfo and never prints it.

  python3 -I apply_config.py --config COPY.plist --changes C1,C2,C3 [--revert --orig BACKUP.plist] [--diff]
  python3 -I apply_config.py --kext-plist Info.plist --lan-aspm on|off      (change C5)

Changes (one concern each):
  C1  disable SSDT-MCHC.aml + SSDT-SBUS.aml (dead: duplicate _ADR 0 / no SMBus driver)
  C2  ACPI->Patch x2 on PLT_RTD3: skip the hidden RP01/RP06 RTD3 blocks (boot-log errors)
  C3  ACPI->Add SSDT-LPSSD3.aml (UART0 + GSPI0 -> D3hot at boot, macOS only)
  C4  DeviceProperties pci-aspm-default=2 (ASPM L1) on RP09 + NVMe SSD
  D0  boot-arg -s0ixpcidump (read-only S0ixStandby PCIe/PM dump)
  S1  boot-args -s0ixl12 -s0ixclkpm (NVMe link L1.2 during Deep Idle only)
  S2  boot-arg  -s0ixlpssd3          (I2C0/I2C1 LPSS D3hot during Deep Idle only)
  S3  boot-arg  -s0ixtpmidle         (firmware TPM idle + locality release, once)
  S4  boot-arg  -s0ixhdapm           (HDA clock gating during Deep Idle only)
  S5  boot-arg  -s0ixacnortc         (no RTC maintenance wakes while on AC)
  X1  Kernel->Emulate Cpuid1Data Comet Lake 0xA0655 -> Ice Lake 0x706E5 (XCPM idle table;
      same value scripts/apply_sleep.py sets without --cml). Opt-in only, not in 'all'.
C5 (RealtekRTL8111 disableASPM=false) is a kext Info.plist edit: --kext-plist.
"""
import argparse
import copy
import difflib
import plistlib
import sys

MARK = 'acpi-opt-20261215'
BOOT_GUID = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
RP09 = 'PciRoot(0x0)/Pci(0x6,0x0)'
NVME = 'PciRoot(0x0)/Pci(0x6,0x0)/Pci(0x0,0x0)'
ASPM_L1 = b'\x02\x00\x00\x00'
CPUID_ICL = bytes.fromhex('e5060700000000000000000000000000')
CPUID_CML = bytes.fromhex('55060a00000000000000000000000000')

C1_PATHS = ('SSDT-MCHC.aml', 'SSDT-SBUS.aml')
C3_ENTRY = {
    'Comment': MARK + ' C3: UART0/GSPI0 (no macOS driver) -> D3hot at boot, Darwin only',
    'Enabled': True,
    'Path': 'SSDT-LPSSD3.aml',
}


def rtd3_patch(port, last):
    find = bytes.fromhex('935244335301' + '1042fa5c2f035f53425f504330305250303' + last)
    repl = bytes.fromhex('9352443353ff' + '1042fa5c2f035f53425f504330305250303' + last)
    return {
        'Base': '',
        'BaseSkip': 0,
        'Comment': MARK + f' C2: PLT_RTD3 If (RD3S == One) -> Ones for hidden {port} '
                          '(ACPICA 2016 Scope-in-MLC error)',
        'Count': 1,
        'Enabled': True,
        'Find': find,
        'Limit': 0,
        'Mask': b'',
        'OemTableId': b'PLT_RTD3',
        'Replace': repl,
        'ReplaceMask': b'',
        'Skip': 0,
        'TableLength': 0x275C9,
        'TableSignature': b'SSDT',
    }


C2_PATCHES = [rtd3_patch('RP01', '1'), rtd3_patch('RP06', '6')]

BOOTARGS = {
    'D0': ['-s0ixpcidump'],
    'S1': ['-s0ixl12', '-s0ixclkpm'],
    'S2': ['-s0ixlpssd3'],
    'S3': ['-s0ixtpmidle'],
    'S4': ['-s0ixhdapm'],
    'S5': ['-s0ixacnortc'],
}
ALL = ['C1', 'C2', 'C3', 'C4'] + list(BOOTARGS)


def is_ours(e, tag):
    return isinstance(e, dict) and str(e.get('Comment', '')).startswith(MARK + ' ' + tag)


def bootargs_get(cfg):
    return cfg['NVRAM']['Add'][BOOT_GUID].get('boot-args', '')


def bootargs_set(cfg, s):
    cfg['NVRAM']['Add'][BOOT_GUID]['boot-args'] = s


def apply(cfg, changes):
    acpi = cfg['ACPI']
    for ch in changes:
        if ch == 'C1':
            for e in acpi['Add']:
                if e.get('Path') in C1_PATHS:
                    e['Enabled'] = False
        elif ch == 'C2':
            acpi['Patch'] = [e for e in acpi['Patch'] if not is_ours(e, 'C2')]
            acpi['Patch'].extend(copy.deepcopy(C2_PATCHES))
        elif ch == 'C3':
            acpi['Add'] = [e for e in acpi['Add'] if e.get('Path') != C3_ENTRY['Path']]
            acpi['Add'].append(dict(C3_ENTRY))
        elif ch == 'C4':
            dp = cfg['DeviceProperties']['Add']
            for path in (RP09, NVME):
                dp.setdefault(path, {})['pci-aspm-default'] = ASPM_L1
        elif ch == 'X1':
            em = cfg['Kernel']['Emulate']
            if bytes(em.get('Cpuid1Mask', b''))[:4] != b'\xff\xff\xff\xff':
                raise SystemExit('X1: unexpected Cpuid1Mask, refusing')
            em['Cpuid1Data'] = CPUID_ICL
        elif ch in BOOTARGS:
            toks = bootargs_get(cfg).split()
            for t in BOOTARGS[ch]:
                if t not in toks:
                    toks.append(t)
            bootargs_set(cfg, ' '.join(toks))
        else:
            raise SystemExit(f'unknown change {ch}')


def revert(cfg, changes, orig):
    """Undo our changes on the CURRENT config (keeps other people's edits).
    orig = the backup taken before install (for values we overwrote)."""
    acpi = cfg['ACPI']
    for ch in changes:
        if ch == 'C1':
            before = {e.get('Path'): e.get('Enabled') for e in orig['ACPI']['Add']} if orig else {}
            for e in acpi['Add']:
                if e.get('Path') in C1_PATHS:
                    e['Enabled'] = before.get(e.get('Path'), True)
        elif ch == 'C2':
            acpi['Patch'] = [e for e in acpi['Patch'] if not is_ours(e, 'C2')]
        elif ch == 'C3':
            acpi['Add'] = [e for e in acpi['Add'] if not is_ours(e, 'C3')]
        elif ch == 'C4':
            dp = cfg['DeviceProperties']['Add']
            odp = orig['DeviceProperties']['Add'] if orig else {}
            for path in (RP09, NVME):
                if path in dp:
                    if path in odp and 'pci-aspm-default' in odp[path]:
                        dp[path]['pci-aspm-default'] = odp[path]['pci-aspm-default']
                    else:
                        dp[path].pop('pci-aspm-default', None)
                    if not dp[path] and path not in odp:
                        del dp[path]
        elif ch == 'X1':
            cfg['Kernel']['Emulate']['Cpuid1Data'] = (
                orig['Kernel']['Emulate']['Cpuid1Data'] if orig else CPUID_CML)
        elif ch in BOOTARGS:
            had = bootargs_get(orig).split() if orig else []
            toks = [t for t in bootargs_get(cfg).split()
                    if t not in BOOTARGS[ch] or t in had]
            bootargs_set(cfg, ' '.join(toks))
        else:
            raise SystemExit(f'unknown change {ch}')


def view(cfg):
    """The parts this tool may touch, as text (no PlatformInfo, no MACs)."""
    out = []
    a = cfg['ACPI']
    out.append('ACPI.Add:')
    for e in a['Add']:
        out.append(f"  [{'x' if e.get('Enabled') else ' '}] {e.get('Path')}  # {e.get('Comment', '')}")
    out.append('ACPI.Delete:')
    for e in a['Delete']:
        out.append(f"  [{'x' if e.get('Enabled') else ' '}] {bytes(e.get('TableSignature', b'')).hex()} "
                   f"all={e.get('All')}  # {e.get('Comment', '')}")
    out.append('ACPI.Patch:')
    for e in a['Patch']:
        f = lambda k: bytes(e.get(k, b'')).hex() if isinstance(e.get(k), (bytes, bytearray)) else e.get(k)
        out.append(f"  [{'x' if e.get('Enabled') else ' '}] sig={f('TableSignature')} oem={f('OemTableId')} "
                   f"len={e.get('TableLength')} cnt={e.get('Count')} find={f('Find')} repl={f('Replace')}"
                   f"  # {e.get('Comment', '')}")
    out.append('ACPI.Quirks: ' + repr(sorted(a['Quirks'].items())))
    out.append('DeviceProperties (RP09/NVMe/LAN only):')
    for p in (RP09, NVME, 'PciRoot(0x0)/Pci(0x1c,0x0)', 'PciRoot(0x0)/Pci(0x1c,0x0)/Pci(0x0,0x0)'):
        v = cfg['DeviceProperties']['Add'].get(p)
        if v is not None:
            out.append(f'  {p}: ' + repr({k: (x.hex() if isinstance(x, bytes) else x)
                                           for k, x in sorted(v.items())}))
    em = cfg['Kernel']['Emulate']
    out.append('Kernel.Emulate: Cpuid1Data=%s Cpuid1Mask=%s' % (bytes(em.get('Cpuid1Data', b'')).hex(),
                                                          bytes(em.get('Cpuid1Mask', b'')).hex()))
    out.append('boot-args: ' + bootargs_get(cfg))
    return out


def lan_aspm(path, on):
    with open(path, 'rb') as fh:
        pl = plistlib.load(fh)
    pers = pl['IOKitPersonalities']['RTL8111 PCIe Adapter']['Driver Parameters']
    old = pers.get('disableASPM')
    pers['disableASPM'] = not on
    with open(path, 'wb') as fh:
        plistlib.dump(pl, fh, sort_keys=False)
    print(f'{path}: disableASPM {old} -> {not on}')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--config')
    ap.add_argument('--changes', default='')
    ap.add_argument('--revert', action='store_true')
    ap.add_argument('--orig', help='pre-install backup config (for --revert)')
    ap.add_argument('--diff', action='store_true')
    ap.add_argument('--kext-plist')
    ap.add_argument('--lan-aspm', choices=['on', 'off'])
    a = ap.parse_args()
    if a.kext_plist:
        lan_aspm(a.kext_plist, a.lan_aspm == 'on')
        return
    if not a.config:
        ap.error('--config required')
    changes = ALL if a.changes == 'all' else [c for c in a.changes.replace(' ', ',').split(',') if c]
    with open(a.config, 'rb') as fh:
        cfg = plistlib.load(fh)
    before = view(cfg)
    if a.revert:
        orig = None
        if a.orig:
            with open(a.orig, 'rb') as fh:
                orig = plistlib.load(fh)
        revert(cfg, changes, orig)
    else:
        apply(cfg, changes)
    after = view(cfg)
    with open(a.config, 'wb') as fh:
        plistlib.dump(cfg, fh, sort_keys=False)
    if a.diff:
        sys.stdout.writelines(l + '\n' for l in difflib.unified_diff(
            before, after, 'before', 'after', lineterm='', n=1))


if __name__ == '__main__':
    main()
