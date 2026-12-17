/*
 * SSDT-HPBATS v2: VirtualSMC (SMCBatteryManager) CBIS/CBSS battery supplement, HP ProBook 4 G1i 14.
 * - CBSS[0] Temperature: EC CBT (@0xE0, 16-bit, deci-Kelvin; HP's own BIX code does (CBT-0xAAC)/10 = degC).
 *   AppleSmartBattery's Temperature is also deci-Kelvin, so the value is passed through unchanged.
 * - CBIS[1] ManufactureDate: EC BDAT (@0xCB, 16-bit, SBS date format, the same field HP's _BIF serial uses).
 * Config 0x00010003: bit0 (supplement present), bit1 ManufactureDate, bit16 Temperature.
 * v2 (compat-audit-20261215): sanity guards -- temperature only if -20..+96.8 C (2532..3700 dK),
 * date only if not 0 / 0xFFFF; otherwise 0xFFFFFFFF ("not available"), never a bogus 0 K.
 * Everything is Darwin-gated and only reads the EC after _REG (ECRG), under HP's own ECMX mutex.
 */
DefinitionBlock ("", "SSDT", 2, "HACK", "HPBATS", 0x00000002)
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
                Local1 = \_SB.PC00.LPCB.EC0.BDAT
                Release (\_SB.PC00.LPCB.EC0.ECMX)
                If ((Local1 != Zero) && (Local1 != 0xFFFF))
                {
                    Local0 [One] = Local1
                }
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
                Local1 = \_SB.PC00.LPCB.EC0.CBT
                Release (\_SB.PC00.LPCB.EC0.ECMX)
                If ((Local1 >= 0x09E4) && (Local1 <= 0x0E74))
                {
                    Local0 [Zero] = Local1
                }
            }
            Return (Local0)
        }
    }
}
