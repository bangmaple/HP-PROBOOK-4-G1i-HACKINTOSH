/*
 * SSDT-ECREG (HP ProBook 4 G1i 14, BIOS 8DEA) - acpi-errfix-20261215 E1
 *
 * Boot log (AppleACPIPlatform = ACPICA 20160930):
 *   ACPI Exception: AE_BAD_PARAMETER, Returned by Handler for [EmbeddedControl]
 *   [ITLB] @00001 #002D: BFC
 *   ACPI Error: Method parse/execution failed [\_SB.PC00.LPCB.EC0.ITLB] / [ECRI] / [_REG], AE_BAD_PARAMETER
 *
 * AppleACPIEC::ecSpaceHandler rejects EC field units wider than 8 bits until
 * ECEnabler (Lilu) routes it, and AppleACPIEC installs its handler - which runs
 * EC0._REG(3,1) -> ECRI -> ITLB - before that route exists. ITLB reads the
 * 16-bit BFC (EC 0x8D-0x8E), aborts, and the rest of ECRI (SBTN, PRIT ->
 * UDTS AC/RAPL/GPU SMI chain, G40E) is skipped at boot.
 *
 * With ITLB fixed, the next abort is PRIT -> EC12 (16-bit EC 0xF9/0x95/0x89;
 * EC13/UDTS read more), found with the AppleACPIEC-emulating acpiexec.
 *
 * Fix: DSDT.aml (two same-length renames inside ECRI only, tools/dsdt_errfix.py
 * --fix E1): ECRI calls XTLB instead of ITLB and XPRI instead of PRIT. ECRI is
 * called only from _REG; _WAK, _Qxx and HPECWake still call ITLB/PRIT directly.
 *   XTLB: macOS = ITLB with BFC read as two 8-bit EC fields (LB1/LB2 get set
 *         at _REG time); other OS = ITLB ().
 *   XPRI: macOS = nothing. PRIT (AC state, UDTS -> DDPL/TM06 AC/RAPL/GPU SMI
 *         chain) cannot run on 8-bit-only EC access; HPECWake.kext already
 *         replays ITLB/GBAP/SBTN/PRIT ~6 s after boot (debug.hpecwake.status),
 *         which is what fixes the GPU clamp today. Other OS = PRIT ().
 * Net effect on macOS: same as today (PRIT runs only via HPECWake), minus the
 * 4 error lines, plus SBTN/LB1/LB2 now done at _REG time.
 * Compiled with iasl 20160930.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "ECREG", 0x00001000)
{
    External (_SB_.PC00.LPCB.EC0_, DeviceObj)
    External (_SB_.PC00.LPCB.EC0_.ECRM, OpRegionObj)
    External (_SB_.PC00.LPCB.EC0_.ITLB, MethodObj)    // 0 Arguments
    External (_SB_.PC00.LPCB.EC0_.PRIT, MethodObj)    // 0 Arguments
    External (_SB_.PC00.LPCB.EC0_.ECRG, IntObj)
    External (_SB_.PC00.LPCB.EC0_.NLB1, IntObj)
    External (_SB_.PC00.LPCB.EC0_.NLB2, IntObj)
    External (_SB_.PC00.LPCB.EC0_.LB1_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.LB2_, FieldUnitObj)

    Scope (\_SB.PC00.LPCB.EC0)
    {
        /* BFC (ECRM Offset 0x8D, 16 bits) as two byte fields */
        Field (ECRM, ByteAcc, NoLock, Preserve)
        {
            Offset (0x8D),
            XBF0,   8,
            XBF1,   8
        }

        Method (XTLB, 0, NotSerialized)
        {
            If (_OSI ("Darwin"))
            {
                Local5 = (XBF0 | (XBF1 << 0x08))
                Local0 = (Local5 * NLB1)
                Local4 = (Local0 / 0x64)
                Divide ((Local4 + 0x09), 0x0A, Local0, Local1)
                Local0 = (Local5 * NLB2)
                Local4 = (Local0 / 0x64)
                Divide ((Local4 + 0x09), 0x0A, Local0, Local2)
                If (ECRG)
                {
                    LB1 = Local1
                    LB2 = Local2
                }
            }
            Else
            {
                ITLB ()
            }
        }

        Method (XPRI, 0, NotSerialized)
        {
            If (_OSI ("Darwin"))
            {
                /* deferred: HPECWake replays PRIT once ECEnabler is live */
            }
            Else
            {
                PRIT ()
            }
        }
    }
}
