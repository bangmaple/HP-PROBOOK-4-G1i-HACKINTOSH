"""Add HP EC fan reading (SMCSuperIO generic EC driver) and 802.11ax (itlwm_he=1) to every OC variant.
HP DSDT: EC0 field FRDC @ 0x2E, GFRM: RPM = (0x3C000 + FRDC/2) / FRDC  -> SMCSuperIO fan0-dividend 0x3C000.
Usage: python3 -I apply_fan_wifi.py <hackintosh root>"""
import os, plistlib, shutil, struct, sys
R = sys.argv[1]; SRC = f'{R}/repo_src/components/09-power-smc-sensors/active/SMCSuperIO.kext'
NV = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
props = {'ec-device': 'generic', 'fan-count': struct.pack('<I', 1), 'fan0-addr': struct.pack('<I', 0x2E),
         'fan0-size': struct.pack('<I', 1), 'fan0-dividend': struct.pack('<I', 0x3C000)}
for v in ('OC', 'OCXE', 'OCSAFE'):
    oc = f'{R}/EFI/{v}'; p = f'{oc}/config.plist'
    c = plistlib.load(open(p, 'rb'))
    kx = f'{oc}/Kexts/SMCSuperIO.kext'
    if not os.path.isdir(kx): shutil.copytree(SRC, kx)
    add = c['Kernel']['Add']
    if not any(k['BundlePath'] == 'SMCSuperIO.kext' for k in add):
        i = max(n for n, k in enumerate(add) if k['BundlePath'] == 'SMCProcessor.kext') + 1
        add.insert(i, dict(Arch='Any', BundlePath='SMCSuperIO.kext', Comment='SMCSuperIO generic EC: HP fan FRDC@0x2E',
                           Enabled=True, ExecutablePath='Contents/MacOS/SMCSuperIO', MaxKernel='', MinKernel='',
                           PlistPath='Contents/Info.plist'))
    c['DeviceProperties']['Add']['PciRoot(0x0)/Pci(0x1f,0x0)'] = props
    a = c['NVRAM']['Add'][NV]
    if 'itlwm_he=1' not in a['boot-args']: a['boot-args'] += ' itlwm_he=1'
    plistlib.dump(c, open(p, 'wb'), sort_keys=False)
    print(v, 'ok', a['boot-args'][-40:])
