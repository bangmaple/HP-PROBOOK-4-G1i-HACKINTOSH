#!/usr/bin/env python3
"""Edit a COPY of an OpenCore 1.0.8 config.plist for the oc-portable kit. Never edits in place.

  python3 -I apply_oc_portable.py MODE IN.plist OUT.plist

MODE
  xe-core     Kernel->Add XeNative.kext + XeGfx.kext (the XeGfx core, firmware linked into the binary), so
              these two come from the EFI instead of the Auxiliary KC. The other four XeGfx kexts
              (Display/IntelFB/AGDC/Accel) link against IOGraphicsFamily/IONDRVSupport/IOAcceleratorFamily2/
              AppleGraphicsDeviceControl, which exist only in the System KC, so they cannot be OC-injected.
  xe-core-off Remove those two entries again (rollback of xe-core).
  gop         Installer / first-boot profile: UEFIGraphicsFB on, XeGfx gates closed (phase/trial/expose 0, fail 1),
              -xeintelfboff, no xegfxaccelboot/nmxintel, xegfx-disp-kms deleted. Boots to a GOP desktop whether
              or not the XeGfx Aux KC exists (use it to run macOS Setup/reinstall and post-install.sh).

Every mode also keeps NVRAM hygiene: the XeGfx gate keys and start counters are in NVRAM->Delete, so a
config-set value always wins over a stale macOS-set one. PlatformInfo is never read, printed or changed.
"""
import plistlib, sys

NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
GATE_KEYS = ['xegfx-disp-phase', 'xegfx-disp-trial', 'xegfx-disp-expose', 'xegfx-disp-fail']
COUNTERS = ['xegfx-disp-starts', 'xeintelfb-starts']
GATE_SAFE = dict(zip(GATE_KEYS, [b'\x00', b'\x00', b'\x00', b'\x01']))

# Order: no Lilu/VirtualSMC dependency (OSBundleLibraries = Apple KPIs + IOPCIFamily + AppleACPIPlatform only,
# all in the Boot KC), so they only need to come before nothing; we place them at the end of Kernel->Add.
XE_KEXTS = [
    ('XeNative.kext', 'Contents/MacOS/XeNative',
     'oc-portable: XeNative 0.17 (BAR0 helper, HP backlight table) - Boot KC deps only'),
    ('XeGfx.kext', 'Contents/MacOS/XeGfx',
     'oc-portable: XeGfx core (GuC/HuC/GSC linked in, xg_fw_embedded) - Boot KC deps only; Display/IntelFB/AGDC/Accel stay in Aux KC'),
]


def entry(bundle, exe, comment):
    return {'Arch': 'x86_64', 'BundlePath': bundle, 'Comment': comment, 'Enabled': True,
            'ExecutablePath': exe, 'MaxKernel': '25.99.99', 'MinKernel': '25.0.0',
            'PlistPath': 'Contents/Info.plist'}


def nvram_hygiene(c):
    dl = c['NVRAM']['Delete'].setdefault(NV, [])
    for k in GATE_KEYS + COUNTERS:
        if k not in dl:
            dl.append(k)


def args_edit(c, add=(), remove=()):
    nv = c['NVRAM']['Add'][NV]
    toks = nv['boot-args'].split()
    toks = [t for t in toks if t not in remove]
    for t in add:
        if t not in toks:
            toks.append(t)
    nv['boot-args'] = ' '.join(toks)
    dl = c['NVRAM']['Delete'].setdefault(NV, [])
    if 'boot-args' not in dl:
        dl.append('boot-args')


def xe_core(c, on=True):
    add = c['Kernel']['Add']
    names = [b for b, _, _ in XE_KEXTS]
    add[:] = [e for e in add if e.get('BundlePath') not in names]
    if on:
        add.extend(entry(*k) for k in XE_KEXTS)


def gop(c):
    for e in c['Kernel']['Add']:
        if e.get('BundlePath') == 'UEFIGraphicsFB.kext':
            e['Enabled'] = True
    xe_core(c, on=False)
    nv = c['NVRAM']['Add'][NV]
    nv.update(GATE_SAFE)
    nv.pop('xegfx-disp-kms', None)
    dl = c['NVRAM']['Delete'].setdefault(NV, [])
    for k in ('xegfx-disp-kms', 'xegfx-disp-bootmode'):
        if k not in dl:
            dl.append(k)
    args_edit(c, add=['-xeintelfboff'], remove=['xegfxaccelboot=1', 'nmxintel'])


def main():
    if len(sys.argv) != 4 or sys.argv[1] not in ('xe-core', 'xe-core-off', 'gop'):
        sys.exit(__doc__)
    mode, src, dst = sys.argv[1:]
    if src == dst:
        sys.exit('refusing to edit in place: OUT must differ from IN')
    with open(src, 'rb') as f:
        c = plistlib.load(f)
    if mode == 'xe-core':
        xe_core(c, True)
    elif mode == 'xe-core-off':
        xe_core(c, False)
    else:
        gop(c)
    nvram_hygiene(c)
    with open(dst, 'wb') as f:
        plistlib.dump(c, f, sort_keys=False)
    ka = [(e['BundlePath'], e['Enabled']) for e in c['Kernel']['Add'] if e['BundlePath'] in
          ('UEFIGraphicsFB.kext', 'XeGfx.kext', 'XeNative.kext')]
    ba = c['NVRAM']['Add'][NV]['boot-args']
    print(f'{mode}: {ka}')
    print(f'  boot-args has xegfxaccelboot={("xegfxaccelboot=1" in ba)} -xeintelfboff={("-xeintelfboff" in ba)}')
    print('  gates:', {k: c['NVRAM']['Add'][NV].get(k) for k in GATE_KEYS + ['xegfx-disp-kms']})


if __name__ == '__main__':
    main()
