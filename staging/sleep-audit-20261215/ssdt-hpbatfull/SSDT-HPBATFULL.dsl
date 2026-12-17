/*
 * SSDT-HPBATFULL (HP ProBook 4 G1i, sleep-audit-20261215): stop the AC "battery not full" dark wakes.
 *
 * On AC the HP EC stops charging a little below Last Full Charge Capacity (seen 12-15: 4418/4520 = 97.7 %, state 0 =
 * neither charging nor discharging). SMCBatteryManager then reports FullyCharged = No while not charging, and powerd
 * schedules GaugingMitigationActions / com.apple.obc maintenance dark wakes every ~4-5 min of AC sleep (pmset log
 * 12-14 17:34 +271 s, 18:00 +40 s, 18:02 +252 s). S0ixStandby flags this as "Battery full state = stuck"
 * (S0ixStandby docs/BATTERY-FULL.md; this is its SSDT-BATFULL adapted to HP without a rename).
 *
 * How: HP's BAT0._BST is "Return (BTST (Zero))" with an unprefixed NameSeg (DSDT bytes A4 42 54 53 54 00), so ACPI
 * name search finds \_SB.BAT0.BTST before \_SB.BTST -- the same shadowing SSDT-HPBATS v3 uses for BTIX. No DSDT edit,
 * no OC rename. BAT1 (_STA 0) still calls \_SB.BTST.
 * Darwin only: when state bits 0-1 are 0 (idle) and remaining is >= 97 % and < last full (\_SB.NBTE[n][3], the
 * package HP's own BTIX fills -- no extra EC access), remaining is reported as last full. Otherwise unchanged.
 * Compile with iasl 20160930 (acpica-2016, macOS's ACPICA).
 */
DefinitionBlock ("", "SSDT", 2, "HACK", "HPBFULL", 0x00010000)
{
    External (_SB_.BAT0, DeviceObj)
    External (_SB_.BTST, MethodObj)    // 1 Arguments
    External (_SB_.NBTE, PkgObj)

    Scope (\_SB.BAT0)
    {
        Method (BTST, 1, Serialized)
        {
            Local0 = \_SB.BTST (Arg0)
            If (!_OSI ("Darwin"))
            {
                Return (Local0)
            }

            If ((ObjectType (Local0) != 0x04) || (SizeOf (Local0) < 0x04))
            {
                Return (Local0)
            }

            Local1 = DerefOf (Local0 [Zero])                    // state: bit0 discharging, bit1 charging
            Local2 = DerefOf (Local0 [0x02])                    // remaining capacity
            Local3 = DerefOf (DerefOf (\_SB.NBTE [Arg0]) [0x03]) // last full charge capacity
            If (((Local1 & 0x03) == Zero) && (Local3 > Zero) && (Local3 < 0xFFFFFFFF) &&
                (Local2 < Local3) && ((Local2 * 0x64) >= (Local3 * 0x61)))
            {
                Name (PKG, Package (0x04) { Zero, Zero, Zero, Zero })
                PKG [Zero] = Local1
                PKG [One] = DerefOf (Local0 [One])
                PKG [0x02] = Local3
                PKG [0x03] = DerefOf (Local0 [0x03])
                Return (PKG)
            }

            Return (Local0)
        }
    }
}
