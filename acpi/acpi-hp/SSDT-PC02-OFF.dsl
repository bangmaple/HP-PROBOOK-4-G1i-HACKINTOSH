/*
 * HP ProBook 4 G1i 14 - hide the secondary host bridge \_SB.PC02 from macOS.
 * The DSDT only creates PC02 inside module-level `If ((PCHA != Zero))`
 * (PCHA = 0 on this machine; Windows never enumerates it). If macOS's ACPI
 * loader still instantiates it, a second PNP0A08 root on the same segment
 * can stall boot at "Still waiting for root device". PC02 has no _STA of its
 * own, so add one that returns 0 under Darwin only.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "PC02OFF", 0x00001000)
{
    External (_SB_.PC02, DeviceObj)

    If (CondRefOf (\_SB.PC02))
    {
        Scope (\_SB.PC02)
        {
            Method (_STA, 0, NotSerialized)  // _STA: Status
            {
                If (_OSI ("Darwin"))
                {
                    Return (Zero)
                }

                Return (0x0F)
            }
        }
    }
}
