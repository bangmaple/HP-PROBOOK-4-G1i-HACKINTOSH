/*
 * SSDT-HPBATS: VirtualSMC CBIS/CBSS battery supplement for HP ProBook 4 G1i.
 * Real battery temperature (EC CBT @0xE0, deci-Kelvin) and manufacture date (EC BDAT @0xCB, SBS format).
 * Config 0x00010003: bit1 ManufactureDate, bit16 Temperature.
 */
DefinitionBlock ("", "SSDT", 2, "HACK", "HPBATS", 0x00000000)
{
    External (_SB_.BAT0, DeviceObj)
    External (_SB_.PC00.LPCB.EC0_.ECMX, MutexObj)
    External (_SB_.PC00.LPCB.EC0_.ECRG, IntObj)
    External (_SB_.PC00.LPCB.EC0_.BSEL, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.CBT_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDAT, FieldUnitObj)

    Scope (\_SB.BAT0)
    {
        Method (CBIS, 0, Serialized)
        {
            Local0 = Package (0x08) { 0x00010003, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
                                      0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF }
            If (_OSI ("Darwin") && \_SB.PC00.LPCB.EC0.ECRG)
            {
                Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
                \_SB.PC00.LPCB.EC0.BSEL = Zero
                Local0 [One] = \_SB.PC00.LPCB.EC0.BDAT
                Release (\_SB.PC00.LPCB.EC0.ECMX)
            }
            Return (Local0)
        }

        Method (CBSS, 0, Serialized)
        {
            Local0 = Package (0x08) { 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
                                      0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF }
            If (_OSI ("Darwin") && \_SB.PC00.LPCB.EC0.ECRG)
            {
                Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
                \_SB.PC00.LPCB.EC0.BSEL = Zero
                Local0 [Zero] = \_SB.PC00.LPCB.EC0.CBT
                Release (\_SB.PC00.LPCB.EC0.ECMX)
            }
            Return (Local0)
        }
    }
}
