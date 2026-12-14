/*
 * HP ProBook 4 G1i 14 - _OSI -> XOSI companion.
 * Requires ACPI rename _OSI -> XOSI. Under macOS answer "true" for every
 * Windows string the HP DSDT checks (max "Windows 2017"), so OSYS >= 2012 and
 * I2C0.TPD0 (SYNA3135) / I2C1.TPL0 (ELAN2513) expose their I2C _CRS.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "XOSI", 0x00001000)
{
    Method (XOSI, 1, NotSerialized)
    {
        Local0 = Package ()
            {
                "Windows 2001",
                "Windows 2001 SP1",
                "Windows 2001.1",
                "Windows 2001 SP2",
                "Windows 2006",
                "Windows 2009",
                "Windows 2012",
                "Windows 2013",
                "Windows 2015",
                "Windows 2016",
                "Windows 2017"
            }
        If (_OSI ("Darwin"))
        {
            Return ((Ones != Match (Local0, MEQ, Arg0, MTR, Zero, Zero)))
        }

        Return (_OSI (Arg0))
    }
}
