#!/usr/bin/env python3
"""Decode S0ixStandby's Arrow Lake SoC PMC status at the last halt.

  python3 -I arl-req-decode.py            read `ioreg -r -c S0ixStandby` and print, per enabled substate,
                                          the REQUIRED status bits that were NOT met at the halt (real blockers)
  python3 -I arl-req-decode.py --selftest offline check of the parser/decoder

Without "ARL SoC LPM requirements" (needs patch 06 + boot-arg -s0ixssramen) it prints every 0 bit instead,
which is only a heuristic list (D3_STS bits of gated IPs, e.g. SPC_D3 with SPC_PG met, are 0 normally).
Read-only: runs ioreg, nothing else.
"""
import os, re, struct, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
MODES = ["S0i2.0", "S0i2.1", "S0i2.2", "S0i3.0", "S0i3.1", "S0i3.2", "S0i3.3", "S0i3.4"]


def load_maps(path=os.path.join(HERE, "S0ixArlTables.h"), pmc="Soc"):
    src = open(path).read()
    maps = []
    for m in re.finditer(r'static const ArlBit kArl' + pmc + r'Map(\d+)\[\] = \{ // (\S+)\n(.*?)\{ 0xFF', src, re.S):
        maps.append((m.group(2), [(int(b), n) for b, n in re.findall(r'\{\s*(\d+), "([^"]+)" \}', m.group(3))]))
    assert len(maps) == 14, len(maps)
    return maps


def lpm_modes(lpm_en, lpm_pri):
    # Linux pmc_core_pmc_get_low_power_modes (same as S0ixArl.cpp arlModes)
    pri_order = [7, 6, 2, 5, 4, 1, 3, 0]
    order = [(lpm_pri >> (4 * i)) & 0xF for i in range(8)]
    if lpm_pri and all(o < 8 for o in order) and len(set(order)) == 8:
        for mode in range(8):
            pri_order[order[mode]] = mode
    return [pri_order[p] for p in range(7, -1, -1) if lpm_en & (1 << pri_order[p])]


def decode(maps, raw, req, modes):
    out = []
    if req is None:
        out.append("no requirement masks (boot with patch 06 + -s0ixssramen); all status bits at 0:")
        for i, (name, ents) in enumerate(maps):
            z = [n for b, n in ents if not (raw[i] >> b) & 1]
            if z:
                out.append("  %-34s %s" % (name, " ".join(z)))
        return out
    for k, mode in enumerate(modes):
        out.append("%s: required but NOT met at the halt:" % MODES[mode])
        hit = 0
        for i, (name, ents) in enumerate(maps):
            r = req[k * 14 + i]
            miss = [n for b, n in ents if (r >> b) & 1 and not (raw[i] >> b) & 1]
            unnamed = [b for b in range(32) if (r >> b) & 1 and not (raw[i] >> b) & 1 and b not in [e[0] for e in ents]]
            if miss or unnamed:
                hit += 1
                out.append("  %-34s %s%s" % (name, " ".join(miss), (" bits %s" % unnamed) if unnamed else ""))
        if not hit:
            out.append("  (none: every required bit was met)")
    return out


def from_ioreg(text, pmc="SoC"):
    raw = re.search(r'"' + pmc + r' raw at halt"="([0-9a-f ]+)\|', text)
    if not raw:
        if pmc != "SoC":
            return None
        sys.exit("no 'SoC raw at halt' yet: sleep once with S0ixStandby (HP patch 02+) loaded")
    raw = [int(x, 16) for x in raw.group(1).split()]
    req = None
    m = re.search(r'"ARL ' + pmc + r' LPM requirements" = <([0-9a-f]+)>', text)
    if m:
        b = bytes.fromhex(m.group(1))
        req = list(struct.unpack("<%dI" % (len(b) // 4), b))
    lp = re.search(pmc + r' PMC 0x[0-9a-f]+ devid 0x[0-9a-f]+: LPM_EN 0x([0-9a-f]+) \([^)]*\), LPM_PRI 0x([0-9a-f]+)', text) \
        or re.search(r'LPM_EN 0x([0-9a-f]+) \([^)]*\), LPM_PRI 0x([0-9a-f]+)', text)
    modes = lpm_modes(int(lp.group(1), 16), int(lp.group(2), 16)) if lp else [0]
    return raw, req, modes


def selftest():
    maps = load_maps()
    raw = [int(x, 16) for x in "010031c8 ff07f9de 8af0c0f7 000ffdf2 00749038 19884000 00000687 0080e000 "
                               "00060008 060c0310 01fc4192 00000884 3f8f18b4 000aaaaa".split()]
    # 12-16 21:48 halt; this machine: LPM_EN 0x80000007, LPM_PRI 0x1246012 -> S0i2.2 S0i2.1 S0i2.0 order
    assert lpm_modes(0x80000007, 0x1246012) == [2, 1, 0] or set(lpm_modes(0x80000007, 0x1246012)) == {0, 1, 2}
    heur = "\n".join(decode(maps, raw, None, [0]))
    for want in ("USB2_PLL_OFF_STS", "SPB_PGD0_PG_STS", "CNVI_PGD0_PG_STS", "CSE_D3_STS", "CPU_C10_REQ_STS",
                 "PCIE_DEEP_PM_REQ_STS", "CNVI_V1P05_REQ_STS"):
        assert want in heur, want
    assert "XHCI_PGD0_PG_STS" not in heur
    # synthetic requirement: only SPB_PG (map1 bit5) and XHCI_PG (map1 bit3, met) for one mode
    req = [0] * 14
    req[1] = (1 << 5) | (1 << 3)
    out = "\n".join(decode(maps, raw, req, [0]))
    assert "SPB_PGD0_PG_STS" in out and "XHCI_PGD0_PG_STS" not in out, out
    req[1] = 1 << 3
    assert "(none" in "\n".join(decode(maps, raw, req, [0]))
    fake = ('"SoC raw at halt"="%s | PPFEAR de" "ARL SoC LPM requirements" = <%s> '
            'LPM_EN 0x80000007 (S0i2.0), LPM_PRI 0x1246012,') % (" ".join("%08x" % v for v in raw),
                                                                 struct.pack("<14I", *req).hex())
    r2, q2, m2 = from_ioreg(fake)
    assert r2 == raw and q2 == req and set(m2) == {0, 1, 2}
    print("selftest ok")


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        selftest()
        sys.exit(0)
    text = subprocess.run(["ioreg", "-r", "-c", "S0ixStandby", "-w0", "-d1", "-l"], capture_output=True, text=True).stdout
    for pmc, tab in (("SoC", "Soc"), ("IOE", "Ioe")):
        r = from_ioreg(text, pmc)
        if r:
            print("== %s PMC ==" % pmc)
            print("\n".join(decode(load_maps(pmc=tab), *r)))
