/* TEST ONLY (acpiexec): helpers to check SSDT-LPSSD3 in the emulator.
 * TPRE presets the GNVS values the real firmware has (UART0/GSPI0 in PCI
 * mode at their ECAM offsets) and a fake BAR0; TRD3/TBAR read back PMCSR and
 * BAR0. Never put this table in an EFI. */
DefinitionBlock ("", "SSDT", 2, "TEST", "NVSPRE", 0x00000001)
{
    External (UM00, FieldUnitObj)
    External (UC00, FieldUnitObj)
    External (SM00, FieldUnitObj)
    External (SC00, FieldUnitObj)
    External (_SB_.PC00.GPCB, MethodObj)    // 0 Arguments

    Method (TCFG, 1, Serialized)
    {
        OperationRegion (TRG, SystemMemory, (\_SB.PC00.GPCB () + Arg0), 0x88)
        Field (TRG, AnyAcc, NoLock, Preserve)
        {
            Offset (0x10),
            BAR0,   64,
            Offset (0x84),
            PMCS,   16
        }
        Return (Package (0x02) { BAR0, PMCS })
    }

    Method (TSET, 1, Serialized)
    {
        OperationRegion (TRG, SystemMemory, (\_SB.PC00.GPCB () + Arg0), 0x88)
        Field (TRG, AnyAcc, NoLock, Preserve)
        {
            Offset (0x10),
            BAR0,   64,
            Offset (0x84),
            PMCS,   16
        }
        BAR0 = 0xFE0FA000
        PMCS = 0x0008      /* D0, No_Soft_Reset set like real LPSS */
    }

    Method (TPRE, 0, NotSerialized)
    {
        UM00 = One
        UC00 = 0x000F0000
        SM00 = One
        SC00 = 0x000F2000
        TSET (UC00)
        TSET (SC00)
    }
}
