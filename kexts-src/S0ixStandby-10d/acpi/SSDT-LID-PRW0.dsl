/*
 * SSDT-LID-PRW0: let opening the lid wake from Deep Idle through the EC's
 * GPE, for a lid device that already has a _PRW macOS doesn't arm for S0.
 * Experimental, per machine.
 *
 * AppleACPIPlatform arms a device's PRW0 package as its S0 wake GPE
 * (IORegistry `acpi-wake-s0-gpe`), next to the firmware's _PRW, the same
 * mechanism as SSDT-PBTN-PRW0 (docs/PBTN-PRW0.md). Unlike SSDT-LIDWAKE it
 * needs no _PRW -> XPRW rename, so it suits a lid device that has a _PRW.
 *
 * ThinkPad L13 Yoga Gen 4 (RPL-U, #9): LID._PRW is GPE 0x17, never armed
 * for Deep Idle; the lid opening is an EC event on GPE 0x6E. With this table
 * `acpi-wake-s0-gpe` = 110 (0x6E), "Wake GPEs armed during halt" includes
 * 0x6E (EC), and opening the lid wakes ("due to LID/UserActivity
 * Assertion"); a 35 min clamshell sleep on battery had no dark wakes
 * (S0i2.0 99.2 %), and on AC (also charging from 57 %) the only dark wakes
 * were macOS RTC maintenance, none from the EC. The table alone is enough:
 * -s0ixecwake isn't needed (AppleACPIPlatform arms the PRW0 GPE). The Dell
 * Latitude 7430 used the same approach (#9). macos/wake-ssdt-gen.sh writes
 * this table for a machine (byte-identical AML on the L13 Yoga).
 *
 * Side effect, as with SSDT-LIDWAKE: any EC event (battery, AC, charging,
 * thermal) can then wake the machine. Test on battery first, then on AC, and
 * watch "Since boot ... dark wakes" in s0ix-status.sh. Not for the HP 840 G8
 * (FINDINGS: lid/EC dark wakes there led to GFX0 hangs).
 *
 * Adapt per machine: the lid path (\_SB.LID here) and the EC GPE (0x6E here:
 * the EC's _GPE, shown as "EC wake" in s0ix-status.sh).
 *
 * From ann0see (#9). BSD-3-Clause.
 */
DefinitionBlock ("", "SSDT", 2, "S0IX", "LIDPRW0", 0x00000001)
{
    External (\_SB_.LID_, DeviceObj)

    Scope (\_SB.LID)
    {
        Name (PRW0, Package (0x02) { 0x6E, 0x03 })
    }
}
