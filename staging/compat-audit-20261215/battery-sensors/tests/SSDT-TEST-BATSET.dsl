/* EMULATOR-ONLY helper for acpiexec: preloads EC battery fields. NEVER put in an EFI. */
DefinitionBlock ("", "SSDT", 2, "TEST", "BATSET", 0x00000000)
{
    External (_SB_.PC00.LPCB.EC0_.CBT_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDAT, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.ECRG, IntObj)
    Method (TSET, 0, NotSerialized)
    {
        \_SB.PC00.LPCB.EC0.ECRG = One
        \_SB.PC00.LPCB.EC0.CBT = 0x0BA0   /* 2976 dK = 24.45 C */
        \_SB.PC00.LPCB.EC0.BDAT = 0x5B5D  /* SBS date 2025-10-29 */
    }
}
