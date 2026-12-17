/*
 * SSDT-LPSSD3 (HP ProBook 4 G1i 14, Arrow Lake-H) -- change C3
 *
 * macOS only: puts the two LPSS functions that have no macOS driver into
 * D3hot once at boot:
 *   UA00  00:1e.0  8086:7725  LPSS UART0   (nothing on it; BT is USB HS10)
 *   SPI0  00:1e.2  8086:7727  LPSS GSPI0   (nothing on it; fingerprint is USB HS04)
 *
 * How: the firmware's own helper \_SB.PC00.SOD3 (Intel reference code), with
 * Arg2 = 0, i.e. only the PMCSR low byte (cfg 0x84) = 3, BAR0 is NOT cleared
 * (the firmware's _PS3 passes Arg2 = 1 and clears BAR0; we don't).
 * UC00 / SC00 are the GNVS ECAM offsets of these functions, UM00 / SM00 their
 * mode (1 = PCI). Nothing happens if a function is not in PCI mode.
 *
 * NOT touched: I2C0/I2C1 (VoodooI2C touchpad/touchscreen), HECI (CSME),
 * 00:0a.0 PMT, 00:14.2 shared SRAM, 00:1f.5 SPI flash, GFX0, CNVi, xHCIs.
 * GNA0 / VPU0 / TCPU are already in D3 at boot (firmware), so not listed.
 *
 * Scope: lasts until the first system sleep. At sleep S0ixStandby (-s0ixd3)
 * handles these functions itself; after a wake IOPCIFamily may leave them in
 * D0 again. Windows/Linux: unchanged (Darwin-gated).
 *
 * Verify after reboot: S0ixStandby with -s0ixpcidump lists the power state
 * of 00:1e.0 / 00:1e.2 (expect D3hot); the boot log must have no new
 * "ACPI Error" lines mentioning UA00 / SPI0 / SOD3.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "LPSSD3", 0x00001000)
{
    External (_SB_.PC00.SOD3, MethodObj)    // 3 Arguments
    External (_SB_.PC00.UA00, DeviceObj)
    External (_SB_.PC00.SPI0, DeviceObj)
    External (UM00, FieldUnitObj)
    External (UC00, FieldUnitObj)
    External (SM00, FieldUnitObj)
    External (SC00, FieldUnitObj)

    Scope (\_SB.PC00.UA00)
    {
        Method (_INI, 0, NotSerialized)  // _INI: Initialize
        {
            If (_OSI ("Darwin"))
            {
                If ((CondRefOf (\_SB.PC00.SOD3) && (UM00 == One)))
                {
                    \_SB.PC00.SOD3 (UC00, One, Zero)
                }
            }
        }
    }

    Scope (\_SB.PC00.SPI0)
    {
        Method (_INI, 0, NotSerialized)  // _INI: Initialize
        {
            If (_OSI ("Darwin"))
            {
                If ((CondRefOf (\_SB.PC00.SOD3) && (SM00 == One)))
                {
                    \_SB.PC00.SOD3 (SC00, One, Zero)
                }
            }
        }
    }
}
