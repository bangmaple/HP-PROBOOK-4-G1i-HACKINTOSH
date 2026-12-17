#!/usr/bin/env python3
r"""acpi-split-20261216 offline test matrix (read-only on all inputs; works in a temp dir).

Models
  mac  ACPICA 20160930 acpiexec (= macOS AppleACPIPlatform's ACPICA) built with the project's
       emulation patches: -em (grouped module-level code, as the live boot log "Executed 132
       blocks" shows), AE_OSI_DARWIN=1 (_OSI("Darwin") true), AE_APPLE_EC8=1 (EC fields > 8 bit
       fail like AppleACPIEC before ECEnabler), AE_APPLE_PCIDEF=1 (Apple default PCI handler).
  win  ACPICA 20260930 acpiexec, defaults: module-level code runs inline while each table loads
       (closest public model of Windows' interpreter), _OSI("Darwin") false, Windows strings true.
Both get the same hardware facts (init file): PCHS != 4, PCHA = 0, PU2C = 10, PU3C = 2,
CRFP = CWFC = 1, GP1E = 1 (acpiexec otherwise reads every NVS field as 0).

Table sets (firmware SSDTs in live XSDT order; TxtSsdt/CAPAHWID are not in the 12-13 dump)
  pristine  firmware DSDT + firmware SSDTs, nothing from OpenCore            (= Windows via F9)
  cur       EFI/OC today: DSDT.aml a83b70e4 + firmware SSDTs with C2 + 16 enabled EFI SSDTs
  new       acpi-split: firmware DSDT + emulated OC patches, firmware SSDTs with C2, 16 EFI
            SSDTs with SSDT-GPEMLC v2, + SSDT-RTCFIX + SSDT-CNVWSTA
  new-noren fail-safe: like new, but only the A-load patches applied (all renames "not found")
  pristine+ssdts  fail-safe: pristine tables, no patches, but every new-set SSDT loaded
usage: run_matrix.py OUTDIR set:model [set:model ...]
"""
import hashlib, json, os, plistlib, re, shutil, subprocess, sys, tempfile
H = os.path.expanduser('~/hackintosh')
W = f'{H}/src/acpi-split'
sys.path.insert(0, f'{W}/tools')
import ocpatch

AE = {'mac': f'{H}/src/pciroot-errfix/acpica-2016/generate/unix/bin/acpiexec',
      'win': f'{H}/downloads/acpica-modern-20261216/src/generate/unix/bin/acpiexec'}
FW_ORDER = [f'ssdt{i}' for i in range(1, 29)] + ['ssdt']        # live XSDT order (OC log)
CUR_SSDTS = ['SSDT-PLUG-ALT', 'SSDT-EC', 'SSDT-RTCAWAC', 'SSDT-USBX', 'SSDT-XOSI', 'SSDT-PNLF',
             'SSDT-ALS0', 'SSDT-PC02-OFF', 'SSDT-DEEPIDLE', 'SSDT-HPECWAKE', 'SSDT-HPFNKEYS',
             'SSDT-LPSSD3', 'SSDT-HPBATS', 'SSDT-HPBATFULL', 'SSDT-ECREG', 'SSDT-GPEMLC']
NEW_EXTRA = ['SSDT-RTCFIX', 'SSDT-CNVWSTA']
INIT = ('PCHS 0x02\nPCHA 0x00\nPU2C 0x0A\nPU3C 0x02\nCRFP 0x01\nCWFC 0x01\nGP1E 0x01\n'
        '\\_SB.PC00.RP01.RD3S 0x01\n\\_SB.PC00.RP06.RD3S 0x01\n')   # RD3S=1 only on RP01/RP06 (acpi-opt C2 notes)
EVALS = [
    r'\_SB.PC00.LPCB.RTC._CRS', r'\_SB.PC00.LPCB.RTC._STA',
    r'\_SB.PC00.AWAC._STA', r'\_SB.PC00.LPCB.AWAC._STA',
    r'\_SB.PC00.CNVW.WRST._STA', r'\_SB.PC00.CNVW._ADR',
    r'\_SB.PC00.LPCB.EC0.ECRG', r'\OSYS',
    r'\_SB.PC00.I2C0.TPD0._CRS',
    r'\_SB.PC00.XHCI.RHUB.HS01._ADR', r'\_SB.PC00.XHCI.RHUB.HS10._ADR', r'\_SB.PC00.XHCI.RHUB.SS02._ADR',
    r'\_SB.PC00.LPCB.EC._STA', r'\_SB.USBX._STA', r'\_SB.PC00.LPCB.ECWK._STA', r'\_SB.ALS0._STA',
    r'\_SB.PC00.GFX0.PNLF._STA', r'\_SB.C000._STA',
    r'\_SB.PC00.LPCB.EC0.LB1', r'\_SB.PC00.LPCB.EC0.LB2', r'\_SB.PC00.LPCB.EC0.XTLB',
    r'\XOSI "Windows 2017"', r'\XOSI "Windows 2022"', r'\XOSI "Linux"',
    r'\_GPE._LC7', r'\_GPE._LA7', r'\_SB.BAT0._STA', r'\_SB.PC00.UA00._INI',
]


def fw_tables(c2):
    t = {'DSDT': bytearray(open(f'{W}/fw/dsdt.aml', 'rb').read())}
    for n in FW_ORDER:
        t[n] = bytearray(open(f'{W}/fw/{n}.aml', 'rb').read())
    if c2:
        cfg = plistlib.load(open(f'{W}/live-OC/config.plist', 'rb'))
        for e in cfg['ACPI']['Patch']:
            if e['Enabled'] and 'C2' in e['Comment']:
                r = ocpatch.apply_patch(t, dict(Comment=e['Comment'], Find=e['Find'], Replace=e['Replace'],
                    TableSignature=e['TableSignature'], OemTableId=e['OemTableId'],
                    TableLength=e['TableLength'], Count=e['Count'], Skip=e['Skip']))
                assert sum(r.values()) == 1, r
        ref = open(f'{H}/usb/acpi-opt-20261215/C2-rtd3-errfix/ssdt10-patched.aml', 'rb').read()
        assert bytes(t['ssdt10']) == ref, 'C2 emulation != acpi-opt ssdt10-patched.aml'
    return t


def build(setname, d):
    """Write the table files for a set into d; return ordered file list."""
    if setname == 'pristine' or setname == 'pristine+ssdts':
        t = fw_tables(c2=False)
    else:
        t = fw_tables(c2=True)
    if setname == 'cur':
        t['DSDT'] = bytearray(open(f'{W}/live-OC/DSDT.aml', 'rb').read())
    elif setname in ('new', 'new-noren', 'simbios'):
        if setname == 'simbios':
            # simulated BIOS update: 3 extra root Names appended -> DSDT length changes
            t['DSDT'] += b'\x08ZZZ1\x00\x08ZZZ2\x00\x08ZZZ3\x00'
            t['DSDT'][4:8] = len(t['DSDT']).to_bytes(4, 'little')
            ocpatch.fix_checksum(t['DSDT'])
        pats = json.load(open(f'{W}/out/patches.json'))
        for p in pats:
            if setname == 'new-noren' and p['group'] != 'A-load':
                continue
            if setname == 'simbios' and p.get('TableLength'):
                q = {k: (bytes.fromhex(v) if k in ('Find', 'Replace', 'TableSignature', 'OemTableId') else v)
                     for k, v in p.items()}
                assert ocpatch.apply_patch({'DSDT': t['DSDT']}, q) == {}, 'length pin did not skip'
                continue
            q = {k: (bytes.fromhex(v) if k in ('Find', 'Replace', 'TableSignature', 'OemTableId') else v)
                 for k, v in p.items()}
            r = ocpatch.apply_patch({'DSDT': t['DSDT']}, q)
            assert r['DSDT'] == p['expect'], (p['Comment'], r)
        if setname == 'new':
            assert bytes(t['DSDT']) == open(f'{W}/out/DSDT-ocpatched.aml', 'rb').read()
    files = []
    for n, b in t.items():
        fn = f'{d}/{"dsdt" if n == "DSDT" else n}.aml'
        open(fn, 'wb').write(b)
        files.append(fn)
    if setname == 'cur':
        efi = [f'{W}/live-OC/{s}.aml' for s in CUR_SSDTS]
    elif setname in ('new', 'new-noren', 'pristine+ssdts', 'simbios'):
        efi = [f'{W}/ssdt/{s}.aml' if os.path.exists(f'{W}/ssdt/{s}.aml') else f'{W}/live-OC/{s}.aml'
               for s in CUR_SSDTS + NEW_EXTRA]
    else:
        efi = []
    for i, s in enumerate(efi):
        fn = f'{d}/z{i:02d}-{os.path.basename(s)}'
        shutil.copy(s, fn)
        files.append(fn)
    return files


def run(setname, model, outdir, extra_init='', extra_evals=()):
    d = tempfile.mkdtemp(prefix=f'split-{setname}-{model}-', dir=os.environ.get('TMPDIR'))
    files = build(setname, d)
    init = f'{d}/init.txt'
    open(init, 'w').write(INIT + extra_init)
    env = dict(os.environ)
    args = [AE[model]]
    if model == 'mac':
        env.update(AE_OSI_DARWIN='1', AE_APPLE_EC8='1', AE_APPLE_PCIDEF='1')
        args += ['-em']
    cmds = ['namespace'] + [f'evaluate {e}' for e in list(EVALS) + list(extra_evals)]
    args += ['-fi', init, '-b', ';'.join(cmds)] + files
    p = subprocess.run(['perl', '-e', 'alarm 300; exec @ARGV'] + args, cwd=d, env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log = p.stdout.decode('latin-1')
    tag = f'{setname}.{model}'
    open(f'{outdir}/{tag}.log', 'w').write(log)
    shutil.rmtree(d)
    return tag, log


def summarize(tag, log):
    msgs = [re.sub(r'\(Node [0-9a-fA-Fx]+\)|0x[0-9A-F]{8,16}\b', '', l).strip()
            for l in log.splitlines() if re.search(r'ACPI (Error|Exception|Warning)|Firmware Error', l)]
    blocks = re.findall(r'Executed (\d+) blocks of module-level', log)
    return dict(tag=tag, errors=sum('Error' in m for m in msgs), exceptions=sum('Exception' in m for m in msgs),
                warnings=sum('Warning' in m for m in msgs), mlc_blocks=blocks, unique_msgs=sorted(set(msgs)))


if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    res = []
    for sm in sys.argv[2:]:
        s, m = sm.split(':')
        tag, log = run(s, m, out)
        res.append(summarize(tag, log))
        r = res[-1]
        print(f"{tag:22s} errors {r['errors']:3d} exceptions {r['exceptions']:3d} warnings {r['warnings']:3d} mlc {r['mlc_blocks']}")
    json.dump(res, open(f'{out}/summary.json', 'w'), indent=1)
