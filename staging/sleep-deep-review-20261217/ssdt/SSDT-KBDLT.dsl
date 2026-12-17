/*
 * SSDT-KBDLT (sleep-deep-review-20261217) - HP ProBook 4 G1i (Arrow Lake-H), BIOS DSDT HPQOEM 8DEA + HPQOEM MS-SSDT
 *
 * Helper methods for S0ixStandby HP patch 10 (keyboard light / early display-off around sleep).
 * Firmware facts (acpi-dump, read 12-17):
 *   - PEPD._DSM Intel fn 3 (display off) -> MSNT (1) -> EC0.ECNT (1): EC0.SLPT = 6, ECUP = 0; fn 4 -> ECNT (0):
 *     SLPT = 0, ECUP = 1. MSNT does nothing when \MSND (MS-SSDT NVS bit 0) is set. Intel fn 5/6 -> MSNT (3/2) ->
 *     ECNT default case (no EC write).
 *   - EC RAM 0x28 = EC0.KBBL (8 bit) is declared but referenced by no ACPI method. Name only suggests
 *     "keyboard backlight"; its meaning is UNPROVEN. No HP WMI (HVWP) command touches the keyboard light.
 *
 *   \_SB.PEPD.KBLQ ()    read-only: bit0 Darwin, bit1 \MSND set, bit2 EC region up (ECRG), bits 8-15 KBBL,
 *                        bits 16-19 SLPT, bit 24 ECUP. 0xFFFFFFFF unless _OSI ("Darwin").
 *   \_SB.PEPD.KBLS (Arg0) write KBBL = Arg0 & 0xFF, return the previous KBBL; 0xFFFFFFFE if the EC region is down.
 * Nothing runs unless S0ixStandby calls it (KBLS only with boot-arg s0ixkbbl=N).
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "KBDLT", 0x00001000)
{
    External (_SB_.PEPD, DeviceObj)
    External (_SB_.PC00.LPCB.EC0_, DeviceObj)
    External (_SB_.PC00.LPCB.EC0_.ECMX, MutexObj)
    External (_SB_.PC00.LPCB.EC0_.ECRG, IntObj)
    External (_SB_.PC00.LPCB.EC0_.ECUP, IntObj)
    External (_SB_.PC00.LPCB.EC0_.KBBL, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.SLPT, FieldUnitObj)
    External (MSND, FieldUnitObj)

    Scope (\_SB.PEPD)
    {
        Method (KBLQ, 0, Serialized)
        {
            If (!_OSI ("Darwin")) { Return (0xFFFFFFFF) }
            Local0 = One
            If (CondRefOf (\MSND)) { If ((\MSND != Zero)) { Local0 |= 0x02 } }
            If (CondRefOf (\_SB.PC00.LPCB.EC0.ECUP)) { If ((\_SB.PC00.LPCB.EC0.ECUP != Zero)) { Local0 |= 0x01000000 } }
            If (CondRefOf (\_SB.PC00.LPCB.EC0.ECRG))
            {
                If ((\_SB.PC00.LPCB.EC0.ECRG != Zero))
                {
                    Local0 |= 0x04
                    Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
                    Local1 = \_SB.PC00.LPCB.EC0.KBBL
                    Local2 = \_SB.PC00.LPCB.EC0.SLPT
                    Release (\_SB.PC00.LPCB.EC0.ECMX)
                    Local0 |= ((Local1 & 0xFF) << 0x08)
                    Local0 |= ((Local2 & 0x0F) << 0x10)
                }
            }
            Return (Local0)
        }

        Method (KBLS, 1, Serialized)
        {
            If (!_OSI ("Darwin")) { Return (0xFFFFFFFF) }
            If (!CondRefOf (\_SB.PC00.LPCB.EC0.ECRG)) { Return (0xFFFFFFFE) }
            If ((\_SB.PC00.LPCB.EC0.ECRG == Zero)) { Return (0xFFFFFFFE) }
            Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
            Local0 = \_SB.PC00.LPCB.EC0.KBBL
            \_SB.PC00.LPCB.EC0.KBBL = (Arg0 & 0xFF)
            Release (\_SB.PC00.LPCB.EC0.ECMX)
            Return (Local0)
        }
    }
}
