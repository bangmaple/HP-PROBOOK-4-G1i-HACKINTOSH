#!/usr/bin/env python3
r"""acpi-split-20261216: will the staged OpenCore ACPI patches still apply?

  check_bios.py dsdt NEW_DSDT.aml [patches.json]
      Dry-run every acpi-split patch on a firmware DSDT dump (e.g. after a BIOS update:
      Windows `tools\acpidump.exe -b -n DSDT`, or an OpenCore SysReport). Prints per patch the
      number of matches vs the tested count and the impact if it would not apply.
  check_bios.py oclog opencore-YYYY-MM-DD-hhmmss.txt [patches.json]
      After a boot: read the OpenCore log on OCBOOT and check that every acpi-split patch
      replaced exactly the tested number of occurrences, that no DSDT was replaced by ACPI->Add,
      and which profile booted. Exit code 0 = all as tested.
"""
import json, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
IMPACT = {
    'A-load': 'macOS: firmware DSDT would be rejected by ACPICA 2016 (no devices, boot fails) -> do not boot this profile; regenerate patches',
    'E1-ecreg': 'cosmetic: 4 EC0._REG ACPI messages come back (HPECWake still replays PRIT)',
    'E2-gpe': 'cosmetic: 2 "\\_GPE" warnings come back (SSDT-GPEMLC v2 stays inert)',
    'E3-cnvw': 'cosmetic: "Could not install PciConfig handler for Root Bridge PC00" comes back',
    'RTC': 'macOS sees RTC IO length 8 again -> HP POST error 005 may return (SSDT-RTCFIX stays inert)',
    'CNVW-STA': 'none expected (WRST._STA returns firmware One on macOS too; SSDT-CNVWSTA stays inert)',
    'XOSI': 'touchpad/touchscreen _CRS selection and OSYS may change on macOS',
}


def load(pj):
    return json.load(open(pj or os.path.join(HERE, '..', 'patches', 'patches.json')))


def count(b, pat):
    n, i = 0, b.find(pat)
    while i >= 0:
        n += 1
        i = b.find(pat, i + 1)
    return n


def dsdt_mode(path, pj):
    b = open(path, 'rb').read()
    sig, ln, oem = b[:4], struct.unpack('<I', b[4:8])[0], b[16:24]
    print(f'{path}: {sig.decode()} OemTableId {oem!r} length {ln}')
    bad = 0
    for p in load(pj):
        f = bytes.fromhex(p['Find'])
        n = count(b, f)
        ok_tab = sig == bytes.fromhex(p['TableSignature']) and oem == bytes.fromhex(p['OemTableId'])
        ok_len = not p['TableLength'] or p['TableLength'] == ln
        exp = p['expect']
        ok = ok_tab and ok_len and n == exp
        bad += not ok
        why = '' if ok else ('table id differs' if not ok_tab else 'TableLength pin differs' if not ok_len else f'{n} matches, tested {exp}')
        print(f"  {'OK ' if ok else 'NO '} {p['group']:9s} {p['site']}  {why:28s} {p['Comment'][:70]}")
        if not ok:
            print(f"        impact: {IMPACT[p['group']]}")
    print('verdict:', 'all patches apply exactly as tested' if not bad else f'{bad} patch(es) would not apply as tested - see impact lines')
    return 1 if bad else 0


def oclog_mode(path, pj):
    L = open(path, 'rb').read().decode('latin-1').splitlines()
    pats = load(pj)
    prof = next((re.search(r'\\EFI\\(\w+)\\', l).group(1) for l in L if 'Booter path' in l and re.search(r'\\EFI\\(\w+)\\', l)), '?')
    print(f'{os.path.basename(path)}: booted profile {prof}')
    res, cur = {}, None
    for l in L:
        m = re.search(r'Applying \d+ byte ACPI patch \((.*)\) at (\d+)', l)
        if m:
            cur = m.group(1).replace('&gt;', '>').replace('&lt;', '<')
            continue
        m = re.search(r'Patching DSDT of (\d+) bytes .* replaced (\d+) of (\d+)', l)
        if m and cur:
            res[cur] = int(m.group(2))
    bad = 0
    for p in pats:
        got = res.get(p['Comment'])
        ok = got == p['expect']
        bad += not ok
        print(f"  {'OK ' if ok else 'NO '} {p['group']:9s} replaced {got if got is not None else 'not run'} (tested {p['expect']})  {p['Comment'][:64]}")
        if not ok:
            print(f"        impact: {IMPACT[p['group']]}")
    repl = [l for l in L if 'Replaced DSDT' in l]
    print(f"  {'OK ' if not repl else 'NO '} no ACPI->Add DSDT replacement" + ('' if not repl else ' (a DSDT.aml is still being injected!)'))
    bad += bool(repl)
    cs = [re.search(r'Refreshed DSDT checksum to (\w+)', l).group(1) for l in L if 'Refreshed DSDT checksum' in l]
    if cs:
        print(f"  {'OK ' if cs[-1].upper() == '9B' else '?? '} final DSDT checksum {cs[-1]} (tested firmware 8DEA + 26 patches = 9B)")
    if not res:
        print('  (no acpi-split patch lines: OpenCore file logging off, or this boot used the old config)')
        bad += 1
    print('verdict:', 'all acpi-split patches applied as tested' if not bad else f'{bad} check(s) differ')
    return 1 if bad else 0


if __name__ == '__main__':
    if len(sys.argv) < 3 or sys.argv[1] not in ('dsdt', 'oclog'):
        raise SystemExit(__doc__)
    sys.exit((dsdt_mode if sys.argv[1] == 'dsdt' else oclog_mode)(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None))
