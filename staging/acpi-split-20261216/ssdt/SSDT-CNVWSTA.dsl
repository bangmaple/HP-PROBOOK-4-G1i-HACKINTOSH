/*
 * SSDT-CNVWSTA (acpi-split-20261216) - HP ProBook 4 G1i, BIOS DSDT HPQOEM 8DEA
 * Replaces the legacy (Honor EFI) global patch "Enable CNVi: CNVW _STA -> Ones", which turned
 * PowerResource \_SB.PC00.CNVW.WRST._STA "Return (One)" into "Return (Ones)" for every OS.
 *
 * Needs OpenCore ACPI->Patch "acpi-split CNVW": CNVW.WRST _STA -> XSTA.
 * macOS (Darwin): Ones, exactly as before.   Every other OS: XSTA () = firmware (One).
 * Fail-safe: defines nothing unless the rename applied.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "CNVWSTA", 0x00001000)
{
    External (_SB_.PC00.CNVW.WRST, PowerResObj)
    External (_SB_.PC00.CNVW.WRST.XSTA, MethodObj)    // 0 Arguments

    If (CondRefOf (\_SB.PC00.CNVW.WRST.XSTA))
    {
        Method (\_SB.PC00.CNVW.WRST._STA, 0, NotSerialized)  // _STA: Status
        {
            If (_OSI ("Darwin"))
            {
                Return (Ones)
            }

            Return (\_SB.PC00.CNVW.WRST.XSTA ())
        }
    }
}
