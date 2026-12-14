"""Give userspace a backlight knob on the HP ProBook 4 G1i (Arc 140T) via XeNative 0.17.

XeGfx 0.0.44 (Honor build) has no panel backlight for this machine ("B1: core has no panel backlight
(0xe00002d8)"), but firmware leaves PWM controller 1 running: BLC_PWM_CTL1 0xC8250 = enabled,
FREQ1 0xC8254 = 0x4B00, DUTY1 0xC8258 = duty -> brightness = DUTY1 / FREQ1.

XeNative's `reg` user-client method (externalMethod selector 6, also inlined doReg) writes
BAR0[table[n]*4] for n <= 5 from an 8-byte-entry table at file offset 0x69c0. Entry 4 is PS_CTRL_A
(0x68180, panel fitter - unused at native 1920x1200). Repoint it to DUTY1 (0xC8258 >> 2 = 0x32096).
doRegSet (selector 17, used by the stride daemon) has its own table at 0x69f0 and is not touched.
Usage: python3 -I patch_xenative_backlight.py <in XeNative binary> <out binary>
"""
import struct, sys

TABLE = 0x69c0
ENTRY = 4
OLD, NEW = 0x68180 >> 2, 0xC8258 >> 2
EXPECT = [0x7019c, 0x70190, 0x70188, 0x6001c, 0x68180, 0x70180]

d = bytearray(open(sys.argv[1], 'rb').read())
got = [struct.unpack_from('<Q', d, TABLE + 8 * i)[0] << 2 for i in range(6)]
if got != EXPECT:
    sys.exit(f'ERROR: unexpected doReg table {[hex(x) for x in got]} - wrong XeNative build; nothing written')
# both dispatch paths must still bound n <= 5 and index this table (48 83 fa 05 = cmp rdx,5 ; 48 83 fe 05 = cmp rsi,5)
assert d[0x1c7d:0x1c81] == bytes.fromhex('4883fa05') and d[0x1326:0x132a] == bytes.fromhex('4883fe05')
struct.pack_into('<Q', d, TABLE + 8 * ENTRY, NEW)
open(sys.argv[2], 'wb').write(d)
print(f'doReg[{ENTRY}]: {OLD << 2:#x} (PS_CTRL_A) -> {NEW << 2:#x} (BLC_PWM_DUTY1) in {sys.argv[2]}')
