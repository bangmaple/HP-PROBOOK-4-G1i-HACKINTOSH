/*
 * SSDT-TCSSD3 (s0ix-blockers-20261216) - HP ProBook 4 G1i (Arrow Lake-H), BIOS DSDT HPQOEM 8DEA + INTEL TcssSsdt
 *
 * Helper methods for S0ixStandby HP patch 08 (-s0ixtcssd3): Type-C subsystem (TCSS) D3cold around the Deep Idle halt.
 * The firmware's own D3cold power resource \_SB.PC00.D3C (TcssSsdt, TXHC _PR0/_PR3) only exists when SA NVS
 * TRTD ("TCSS RTD3") != 0. On this machine it is absent, so these methods also carry the firmware's TCOF/TCON
 * sequence on the IOM register (IOMB + 0x40: bit 15 TD3C request, bit 16 TACK), byte for byte as TcssSsdt does.
 *
 *   \_SB.PEPD.TCSQ ()  read-only status: bit0 Darwin, bit1 TRTD != 0, bit2 \_SB.PC00.D3C exists, bit3 IOMB != 0,
 *                      bit4 TD3C, bit5 TACK, bit6 DPOF, bit7 a TXHC/TDM0/TDM1 SD3C veto is set
 *   \_SB.PEPD.TCSO (Arg0) D3cold on.  Arg0 = 0: only through the firmware's D3C._OFF (returns 1), else 0xF0.
 *                      Arg0 = 1: also allow the direct IOM write when D3C is absent (returns 2).
 *   \_SB.PEPD.TCSN ()  D3cold off: D3C._ON, or TD3C = 0 and wait up to 100 ms for TACK = 0 (firmware TCON).
 *                      Returns 1 / 2, | 0x80 if TACK did not clear.
 * Every method returns 0xFF and does nothing unless _OSI ("Darwin"). Nothing runs unless S0ixStandby calls it.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "TCSSD3", 0x00001000)
{
    External (_SB_.PEPD, DeviceObj)
    External (_SB_.PC00.D3C_, PowerResObj)
    External (_SB_.PC00.D3C_._ON_, MethodObj)
    External (_SB_.PC00.D3C_._OFF, MethodObj)
    External (_SB_.PC00.TXHC.SD3C, IntObj)
    External (_SB_.PC00.TDM0.SD3C, IntObj)
    External (_SB_.PC00.TDM1.SD3C, IntObj)
    External (TRTD, FieldUnitObj)
    External (IOMB, FieldUnitObj)

    Scope (\_SB.PEPD)
    {
        Method (TCVT, 0, NotSerialized)
        {
            Local0 = Zero
            If (CondRefOf (\_SB.PC00.TXHC.SD3C)) { Local0 |= \_SB.PC00.TXHC.SD3C }
            If (CondRefOf (\_SB.PC00.TDM0.SD3C)) { Local0 |= \_SB.PC00.TDM0.SD3C }
            If (CondRefOf (\_SB.PC00.TDM1.SD3C)) { Local0 |= \_SB.PC00.TDM1.SD3C }
            Return (Local0)
        }

        Method (TCSQ, 0, Serialized)
        {
            If (!_OSI ("Darwin")) { Return (0xFF) }
            Local0 = One
            If (CondRefOf (\TRTD)) { If ((\TRTD != Zero)) { Local0 |= 0x02 } }
            If (CondRefOf (\_SB.PC00.D3C)) { Local0 |= 0x04 }
            If ((TCVT () != Zero)) { Local0 |= 0x80 }
            If (CondRefOf (\IOMB))
            {
                If ((\IOMB != Zero))
                {
                    Local0 |= 0x08
                    OperationRegion (IOMQ, SystemMemory, \IOMB, 0x44)
                    Field (IOMQ, DWordAcc, NoLock, Preserve)
                    {
                        Offset (0x40),
                            ,   15,
                        TD3C,   1,
                        TACK,   1,
                        DPOF,   1
                    }
                    If (TD3C) { Local0 |= 0x10 }
                    If (TACK) { Local0 |= 0x20 }
                    If (DPOF) { Local0 |= 0x40 }
                }
            }
            Return (Local0)
        }

        Method (TCSO, 1, Serialized)
        {
            If (!_OSI ("Darwin")) { Return (0xFF) }
            If ((TCVT () != Zero)) { Return (0xF1) }
            If (CondRefOf (\_SB.PC00.D3C))
            {
                \_SB.PC00.D3C._OFF ()
                Return (One)
            }
            If ((Arg0 != One)) { Return (0xF0) }
            If (!CondRefOf (\IOMB)) { Return (0xF2) }
            If ((\IOMB == Zero)) { Return (0xF2) }
            OperationRegion (IOMO, SystemMemory, \IOMB, 0x44)
            Field (IOMO, DWordAcc, NoLock, Preserve)
            {
                Offset (0x40),
                    ,   15,
                TD3C,   1
            }
            TD3C = One
            Return (0x02)
        }

        Method (TCSN, 0, Serialized)
        {
            If (!_OSI ("Darwin")) { Return (0xFF) }
            If (CondRefOf (\_SB.PC00.D3C))
            {
                \_SB.PC00.D3C._ON ()
                Return (One)
            }
            If (!CondRefOf (\IOMB)) { Return (0xF2) }
            If ((\IOMB == Zero)) { Return (0xF2) }
            OperationRegion (IOMN, SystemMemory, \IOMB, 0x44)
            Field (IOMN, DWordAcc, NoLock, Preserve)
            {
                Offset (0x40),
                    ,   15,
                TD3C,   1,
                TACK,   1
            }
            If ((TD3C == Zero)) { Return (0x02) }
            TD3C = Zero
            Local0 = Zero
            While (((TACK != Zero) && (Local0 < 0x64)))
            {
                Sleep (One)
                Local0++
            }
            If ((Local0 == 0x64)) { Return (0x82) }
            Return (0x02)
        }
    }
}
