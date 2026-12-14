"""Extract the DMIC capture endpoint's 48 kHz/2ch format blob from this Mac's ACPI NHLT (IORegistry "ACPI Tables")
or from an NHLT file given as argv[2] (macOS 26 no longer publishes "ACPI Tables"; dump it from Windows/Linux, e.g.
acpi-dump/nhlt.dat). Writes the raw blob to argv[1]. Run with python3 -I."""
import plistlib, struct, subprocess, sys

def nhlt_from_ioreg():
    x = subprocess.run(['ioreg', '-a', '-r', '-c', 'AppleACPIPlatformExpert', '-d', '1'], capture_output=True).stdout
    for node in plistlib.loads(x):
        t = node.get('ACPI Tables', {})
        if 'NHLT' in t:
            return t['NHLT']
    raise SystemExit('no NHLT in ACPI Tables')

b = open(sys.argv[2], 'rb').read() if len(sys.argv) > 2 else nhlt_from_ioreg()
assert b[:4] == b'NHLT', 'not an NHLT table'
o = 36; n = b[o]; o += 1
for _ in range(n):
    L, lt, inst, ven, dev, rev, sub, dt, dr, vb = struct.unpack_from('<IBBHHHIBBB', b, o)
    p = o + 19; cs = struct.unpack_from('<I', b, p)[0]; p += 4 + cs; nf = b[p]; p += 1
    for _f in range(nf):
        tag, ch, sr, abps, ba, bps, cb, vbits, cm = struct.unpack_from('<HHIIHHHHI', b, p); p += 40
        bs = struct.unpack_from('<I', b, p)[0]; blob = b[p + 4:p + 4 + bs]; p += 4 + bs
        if lt == 2 and dr == 1 and ch == 2 and sr == 48000 and bps == 32:
            open(sys.argv[1], 'wb').write(blob)
            print(f'DMIC blob {bs} bytes (PDM capture, 2ch 48 kHz {bps}/{vbits}-bit)')
            sys.exit(0)
    o += L
raise SystemExit('no 2ch/48 kHz/32-bit PDM capture format in NHLT')
