/*
 * SSDT-RTCFIX (acpi-split-20261216) - HP ProBook 4 G1i, BIOS DSDT HPQOEM 8DEA
 * Replaces the old DSDT.aml byte edit "RTC _CRS IO(0x70) length 8 -> 2" (patch_dsdt.py),
 * which was applied to every OS booted through OpenCore.
 *
 * Needs OpenCore ACPI->Patch "acpi-split RTC": \_SB.PC00.LPCB.RTC  Name (_CRS) -> XCRS.
 * macOS (Darwin): IO 0x70-0x71 only, so AppleRTC never writes the CMOS bytes that HP's BIOS
 *                 checksums (POST error 005 "Real-Time Clock Power Loss").
 * Every other OS: the firmware resource template, unchanged (Return XCRS).
 * Fail-safe: if the patch did not apply (BIOS update changed the RTC bytes), XCRS does not
 * exist and this table defines nothing; the firmware _CRS stays.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "RTCFIX", 0x00001000)
{
    External (_SB_.PC00.LPCB.RTC_, DeviceObj)
    External (_SB_.PC00.LPCB.RTC_.XCRS, BuffObj)

    If (CondRefOf (\_SB.PC00.LPCB.RTC.XCRS))
    {
        Method (\_SB.PC00.LPCB.RTC._CRS, 0, Serialized)  // _CRS: Current Resource Settings
        {
            If (_OSI ("Darwin"))
            {
                Return (ResourceTemplate ()
                {
                    IO (Decode16,
                        0x0070,             // Range Minimum
                        0x0070,             // Range Maximum
                        0x01,               // Alignment
                        0x02,               // Length (firmware: 0x08)
                        )
                    IRQNoFlags ()
                        {8}
                })
            }

            Return (\_SB.PC00.LPCB.RTC.XCRS)
        }
    }
}
