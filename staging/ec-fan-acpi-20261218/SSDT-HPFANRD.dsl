/*
 * SSDT-HPFANRD: fan RPM for SMCSuperIO through AML (fan0-acpi = "XFRM").
 * \_TZ.GFRM takes EC0.ECMX and reads EC0.FRDC (offset 0x2E) through AppleACPIEC, so the read is
 * serialised with every other EC access. SMCSuperIO's raw port I/O was not ("EC OBF=1 poll timed out").
 */
DefinitionBlock ("", "SSDT", 2, "HPPB", "HPFANRD", 0x00000000)
{
    External (_SB_.PC00.LPCB.EC0_, DeviceObj)
    External (_TZ_.GFRM, MethodObj)

    Scope (_SB.PC00.LPCB.EC0)
    {
        Method (XFRM, 0, Serialized)
        {
            If (_OSI ("Darwin"))
            {
                Return (\_TZ.GFRM ())
            }
            Return (Zero)
        }
    }
}
