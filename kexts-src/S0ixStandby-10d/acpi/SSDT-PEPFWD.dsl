/*
 * SSDT-PEPFWD — a PNP0D80 device for firmware whose LPS0 device is hidden
 *
 * S0ixStandby.kext matches the Modern Standby (LPS0) device by PNP0D80.
 * Some firmware has \_SB.PEPD but its _STA returns 0 outside Windows (for
 * example a check on OSYS or a BIOS S0ix option), so macOS publishes no
 * PNP0D80 device and the kext never loads at boot: `ioreg -c S0ixStandby`
 * is empty, while `kmutil load` by hand works (#9, ThinkPad L13 Yoga Gen 4).
 *
 * This adds \_SB.PEPX (PNP0D80, Darwin only, and only while PEPD reports
 * itself absent) whose _DSM forwards to PEPD's _DSM. Use it together with
 * SSDT-DEEPIDLE. A PEPD without _STA is always present, so then PEPX stays
 * off. Not needed if `ioreg -rn PEPD` already shows the device.
 * If the firmware's LPS0 device has another name than PEPD, change the
 * paths below.
 *
 * From ann0see (#9). Licence: BSD-3-Clause.
 */
DefinitionBlock ("", "SSDT", 2, "S0IX", "PEPFWD", 0x00000010)
{
    External (_SB_.PEPD, DeviceObj)
    External (_SB_.PEPD._STA, MethodObj)
    External (_SB_.PEPD._DSM, MethodObj)

    Scope (\_SB)
    {
        Device (PEPX)
        {
            Name (_HID, "PNP0D80")
            Name (_UID, "S0IX-FWD")
            Method (_STA, 0, NotSerialized)
            {
                If (_OSI ("Darwin"))
                {
                    If (CondRefOf (\_SB.PEPD._STA))
                    {
                        If (!\_SB.PEPD._STA ())
                        {
                            Return (0x0F)
                        }
                    }
                }

                Return (Zero)
            }

            Method (_DSM, 4, NotSerialized)
            {
                Return (\_SB.PEPD._DSM (Arg0, Arg1, Arg2, Arg3))
            }
        }
    }
}
