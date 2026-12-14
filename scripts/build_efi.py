"""Rebuild OpenCore EFI for HP ProBook 4 G1i 14 (Core Ultra 7 255H / Arc 140T)
starting from the HONOR MagicBook Art 14 2025 repo (same CPU/GPU/PCH).
Run inside WSL:  python3 -I build_efi.py <hackintosh_root>
"""
import base64, os, plistlib, shutil, sys

ROOT = sys.argv[1]
REPO = f'{ROOT}/repo_src/components'
OCX = f'{ROOT}/tools/oc/x/X64/EFI'
DL = f'{ROOT}/tools/dl'
HPACPI = f'{ROOT}/acpi-hp'
OUT = f'{ROOT}/EFI'

SMBIOS = dict(  # generated locally with macserial 2.1.8 (WSL) + uuidgen
    SystemSerialNumber='XXXXXXXXXXXX',
    MLB='XXXXXXXXXXXXXXXXX',
    SystemUUID='00000000-0000-0000-0000-000000000000',
    ROM=bytes.fromhex('000000000000'),  # Realtek RTL8111H MAC (en0)
)


def cp(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    (shutil.copytree if os.path.isdir(src) else shutil.copy2)(src, dst)


# ---------------------------------------------------------------- files
shutil.rmtree(OUT, ignore_errors=True)
B = f'{REPO}/01-bootloader-opencore'
cp(f'{OCX}/BOOT/BOOTx64.efi', f'{OUT}/BOOT/BOOTx64.efi')          # official 1.0.8 DEBUG
cp(f'{OCX}/OC/OpenCore.efi', f'{OUT}/OC/OpenCore.efi')            # == repo binary
for d in ('OpenRuntime.efi', 'ResetNvramEntry.efi'):
    cp(f'{OCX}/OC/Drivers/{d}', f'{OUT}/OC/Drivers/{d}')
for d in ('HfsPlus.efi', 'apfs_aligned.efi'):                     # not in OC zip
    cp(f'{B}/Drivers/{d}', f'{OUT}/OC/Drivers/{d}')
for t in ('OpenShell.efi', 'ControlMsrE2.efi'):
    cp(f'{OCX}/OC/Tools/{t}', f'{OUT}/OC/Tools/{t}')
# OpenCanopy GUI (macOS-style picker, Acidanthera GoldenGate theme)
cp(f'{OCX}/OC/Drivers/OpenCanopy.efi', f'{OUT}/OC/Drivers/OpenCanopy.efi')
RES = f'{DL}/OcRes'  # official OcBinaryData resources
for r in ('Font', 'Label', 'Image/Acidanthera/GoldenGate'):
    cp(f'{RES}/{r}', f'{OUT}/OC/Resources/{r}')

ACPI_REPO = ['SSDT-PLUG-ALT', 'SSDT-EC', 'SSDT-RTCAWAC', 'SSDT-USBX', 'SSDT-PNLF',
             'SSDT-ALS0', 'SSDT-SBUS', 'SSDT-MCHC']
ACPI_HP = ['DSDT', 'APIC', 'SSDT-XOSI', 'SSDT-PC02-OFF', 'SSDT-DEEPIDLE']
for a in ACPI_REPO:
    cp(f'{REPO}/02-acpi/enabled/{a}.aml', f'{OUT}/OC/ACPI/{a}.aml')
for a in ACPI_HP:
    cp(f'{HPACPI}/{a}.aml', f'{OUT}/OC/ACPI/{a}.aml')

K = f'{OUT}/OC/Kexts'
KEXT_SRC = {
    **{k: f'{B}/CoreKexts' for k in ('Lilu', 'AMFIPass', 'RestrictEvents', 'VirtualSMC', 'AppleMCEReporterDisabler')},
    'WhateverGreen': f'{REPO}/03-graphics-arc140t/oc-kexts',
    'VoodooHDA_BL': f'{REPO}/04-audio-alc256/active',
    'AirportItlwm': f'{REPO}/05-network-wifi-ethernet/active',
    'BlueToolFixup': f'{REPO}/06-bluetooth/active',
    **{k: f'{REPO}/06-bluetooth/active' for k in ('IntelBTPatcher', 'IntelBluetoothFirmware')},  # Honor 2.5.3 (2.5.4 fork: bluetoothd crash loop)
    'S0ixStandby': f'{DL}/S0ix',
    **{k: f'{REPO}/07-input-trackpad-keyboard/active' for k in ('BrightnessKeys', 'VoodooI2C', 'VoodooI2CHID', 'VoodooPS2Controller')},
    **{k: f'{REPO}/08-usb-thunderbolt/active' for k in ('USBToolBox', 'UTBMap')},
    **{k: f'{REPO}/09-power-smc-sensors/active' for k in ('CPUFriend', 'CPUFriendDataProvider', 'CpuTopologyRebuild', 'CpuTscSync',
                                                          'SMCBatteryManager', 'SMCLightSensor', 'SMCProcessor')},
    'ECEnabler': f'{DL}/ECEnabler',
    'RealtekRTL8111': f'{DL}/RTL8111/RealtekRTL8111-V3.0.0/Release',
    'UEFIGraphicsFB': f'{DL}/UEFIGraphicsFB',
    'NVMeFix': f'{DL}/NVMeFix',
}
for k, src in KEXT_SRC.items():
    cp(f'{src}/{k}.kext', f'{K}/{k}.kext')


# ---------------------------------------------------------------- USB map
def port(n, conn):
    return {'UsbConnector': conn, 'port': n.to_bytes(4, 'little')}


def utb(ident, ports, count):
    return {'CFBundleIdentifier': 'com.dhinakg.USBToolBox.kext', 'IOClass': 'USBToolBox',
            'IOMatchCategory': 'USBToolBox', 'IONameMatch': ident, 'IOProviderClass': 'IOPCIDevice',
            'IOProviderMergeProperties': {'port-count': count.to_bytes(4, 'little'), 'ports': ports}}


# From Windows root-hub IOCTL dump (scripts/dump_usb_ports.ps1 -> acpi-dump/usb-ports.txt),
# cross-checked with HP ssdt19 _UPC:
#   USB-C #1 = XHCI p1 (USB2)  + TXHC p2 (SS01)   USB-C #2 = XHCI p3 + TXHC p4 (SS03)
#   USB-A #1 = XHCI p6 (USB2)  + TXHC p5 (SS04)   USB-A #2 = XHCI p9 + XHCI p13 (SS01)
#   internal: XHCI p4 ELAN fingerprint, p5 HP 5MP + IR camera, p10 Intel BT
#   not connectable (omitted): XHCI p2,7,8,11,12,14; TXHC p1,3
umap = plistlib.load(open(f'{K}/UTBMap.kext/Contents/Info.plist', 'rb'))
umap['IOKitPersonalities'] = {
    'HP-G1i-XHCI-UTB': utb('pci8086,777d', {
        'HS01': port(1, 9), 'HS03': port(3, 9), 'HS04': port(4, 255), 'HS05': port(5, 255),
        'HS06': port(6, 3), 'HS09': port(9, 3), 'HS10': port(10, 255), 'SS01': port(13, 3)}, 14),
    'HP-G1i-TXHC-UTB': utb('pci8086,7ec0', {
        'SS01': port(2, 9), 'SS03': port(4, 9), 'SS04': port(5, 3)}, 5),
}
plistlib.dump(umap, open(f'{K}/UTBMap.kext/Contents/Info.plist', 'wb'))

# ---------------------------------------------------------------- config.plist
c = plistlib.load(open(f'{B}/config.redacted.plist', 'rb'))
acpi = c['ACPI']
acpi['Add'] = [{'Comment': a, 'Enabled': True, 'Path': f'{a}.aml'} for a in
               ['DSDT', 'APIC', 'SSDT-PLUG-ALT', 'SSDT-EC', 'SSDT-RTCAWAC', 'SSDT-USBX', 'SSDT-XOSI',
                'SSDT-PNLF', 'SSDT-ALS0', 'SSDT-SBUS', 'SSDT-MCHC', 'SSDT-PC02-OFF']]
acpi['Add'][0]['Comment'] = 'HP DSDT patched for macOS ACPICA 2016: module-level If(PCHS!=4 / PCHA==0 / PU2C / PU3C) -> Scope (scripts/make_dsdt.sh)'
acpi['Add'][1]['Comment'] = 'MADT rebuilt: x2APIC(type 9) -> Local APIC(type 0) for macOS'
acpi['Add'].append({'Comment': 'S0ixStandby Deep Idle (LPS0/LXEN) - EXPERIMENTAL, enable with S0ixStandby.kext', 'Enabled': False, 'Path': 'SSDT-DEEPIDLE.aml'})
dmar = acpi['Delete'][0]
acpi['Delete'] = [dict(dmar, Comment='Drop firmware MADT (x2APIC-only), replaced by APIC.aml', Enabled=True,
                       All=True, TableSignature=b'APIC', OemTableId=bytes(8), TableLength=0), dmar]
acpi['Patch'] = [p for p in acpi['Patch'] if 'XOSI' in p['Comment'] or 'CNVW' in p['Comment']]
assert len(acpi['Patch']) == 2

dp = c['DeviceProperties']['Add']
dp['PciRoot(0x0)/Pci(0x1c,0x0)/Pci(0x0,0x0)'] = {'built-in': bytes([1]), 'model': 'Realtek RTL8111H Gigabit Ethernet'}  # en0 built-in for iServices
dp['PciRoot(0x0)/Pci(0x14,0x3)']['model'] = 'Intel Wi-Fi 6E AX211 (CNVi 7740, spoofed 7E40)'

ker = c['Kernel']
DROP = {'SMCSuperIO.kext', 'AppleALC.kext', 'NMXGPU.kext', 'LatitudePanelClaim.kext', 'LatitudeMTLFB.kext', 'SimpleHDA.kext',
        'IntelBluetoothInjector.kext', 'UTBDefault.kext', 'NullEthernet.kext'}
add = [k for k in ker['Add'] if k['BundlePath'] not in DROP]
tmpl = dict(Arch='Any', Comment='', Enabled=True, MaxKernel='', MinKernel='', PlistPath='Contents/Info.plist')
for k in add:
    if k['BundlePath'] == 'NVMeFix.kext':
        k.update(Enabled=True, Comment='NVMeFix 1.1.3 - WD SN5000S (15B7:5036) APST/power')
lilu = next(i for i, k in enumerate(add) if k['BundlePath'] == 'Lilu.kext')
add.insert(lilu + 1, dict(tmpl, BundlePath='ECEnabler.kext', ExecutablePath='Contents/MacOS/ECEnabler',
                          Comment='ECEnabler 1.0.6 - HP EC0 16-bit battery fields'))
# Arc 140T has no macOS framebuffer driver: without one WindowServer finds no display and the
# boot stalls right after "Successfully spawned CVMServer". UEFIGraphicsFB publishes the UEFI
# GOP framebuffer as an IOFramebuffer (same as MotoBook 60 Pro / Arc 130T). WEG off (nothing to do).
add.insert(lilu + 2, dict(tmpl, BundlePath='UEFIGraphicsFB.kext', ExecutablePath='Contents/MacOS/UEFIGraphicsFB',
                          Comment='UEFIGraphicsFB 1.0.0 - GOP framebuffer for unsupported Arc 140T (7D51)'))
for k in add:
    if k['BundlePath'] == 'WhateverGreen.kext':
        k.update(Enabled=False, Comment='WhateverGreen: disabled, no Apple framebuffer for Xe-LPG (re-enable only for XeGfx stack)')
add.append(dict(tmpl, BundlePath='S0ixStandby.kext', ExecutablePath='Contents/MacOS/S0ixStandby', Enabled=False,
                Comment='S0ixStandby 0.10.2 EXPERIMENTAL S0ix sleep - enable with SSDT-DEEPIDLE after install is stable'))
add.append(dict(tmpl, BundlePath='RealtekRTL8111.kext', ExecutablePath='Contents/MacOS/RealtekRTL8111',
                Comment='RealtekRTL8111 3.0.0 - RTL8111H 10EC:8168 rev 15'))
for k in add:
    if k['BundlePath'] == 'UTBMap.kext':
        k['Comment'] = 'HP ProBook 4 G1i USB map (XHCI 777D + TXHC 7EC0)'
ker['Add'] = add
ker['Quirks']['AppleXcpmCfgLock'] = True
ker['Quirks']['DisableRtcChecksum'] = True  # HP RTC Power Loss (005): don't touch CMOS checksum 0x58-0x59  # HP CFG Lock state unknown; check with ControlMsrE2

misc = c['Misc']
c['UEFI']['Drivers'].append(dict(c['UEFI']['Drivers'][0], Path='OpenCanopy.efi', Comment='GUI picker', Enabled=True))
boot = misc['Boot']
boot.update(PickerMode='External', PickerVariant='Acidanthera\\GoldenGate', PickerAttributes=17,
            PollAppleHotKeys=True, ShowPicker=True, Timeout=5, HideAuxiliary=False)
misc['Debug'].pop('LogFile', None)               # not in OC 1.0.8 schema (ocvalidate)
misc['Security'].pop('AllowNvramReset', None)    # superseded by ResetNvramEntry.efi
for d in c['UEFI']['Drivers']:                   # apfs_aligned entry lacked keys
    d.setdefault('Arguments', ''); d.setdefault('Comment', ''); d.setdefault('HideVerbose', False)
misc['Tools'].append(dict(misc['Tools'][0], Name='ControlMsrE2', Path='ControlMsrE2.efi', Flavour='Auto',
                          Comment='Check/unlock CFG Lock (MSR 0xE2)', Auxiliary=True))

nv = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
nv['boot-args'] = ('keepsyms=1 -v debug=0x100 msgbuf=33554432 -amfipassbeta amfi_get_out_of_my_way=0x1 '
                   'amfi=0x80 ipc_control_port_options=0 itlwm_cc=VN voodoo-layout-id=97 '
                   '-vi2c-force-polling -ibtcompatbeta -cpufbeta -cputsbeta ctra2=unifypset ctra2_hwp=auto')
nv.pop('nullmoth-panel-once', None)

pg = c['PlatformInfo']['Generic']
pg.update(SMBIOS)

plistlib.dump(c, open(f'{OUT}/OC/config.plist', 'wb'), sort_keys=False)

# ---------------------------------------------------------------- self-check
c2 = plistlib.load(open(f'{OUT}/OC/config.plist', 'rb'))
missing = [k['BundlePath'] for k in c2['Kernel']['Add'] if k['Enabled'] and not os.path.isdir(f'{K}/{k["BundlePath"]}')]
missing += [a['Path'] for a in c2['ACPI']['Add'] if a['Enabled'] and not os.path.isfile(f'{OUT}/OC/ACPI/{a["Path"]}')]
missing += [d['Path'] for d in c2['UEFI']['Drivers'] if d['Enabled'] and not os.path.isfile(f'{OUT}/OC/Drivers/{d["Path"]}')]
missing += [t['Path'] for t in c2['Misc']['Tools'] if t['Enabled'] and not os.path.isfile(f'{OUT}/OC/Tools/{t["Path"]}')]
for k in c2['Kernel']['Add']:
    if k['Enabled'] and k['ExecutablePath'] and not os.path.isfile(f'{K}/{k["BundlePath"]}/{k["ExecutablePath"]}'):
        missing.append(k['BundlePath'] + '/' + k['ExecutablePath'])
assert not missing, missing
assert 'REDACTED' not in open(f'{OUT}/OC/config.plist').read()
shipped = sorted(os.listdir(K))
listed = sorted({k['BundlePath'].split('/')[0] for k in c2['Kernel']['Add']})
assert shipped == listed, (set(shipped) ^ set(listed))
print('EFI built OK:', len(c2['Kernel']['Add']), 'kext entries,', sum(k['Enabled'] for k in c2['Kernel']['Add']), 'enabled;',
      len(c2['ACPI']['Add']), 'ACPI;', 'kext dirs:', len(shipped))
