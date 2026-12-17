/*
 * SSDT-HPPL  (staged 2026-12-15, NOT installed)
 *
 * Problem: on macOS nothing calls \_SB.IETM._OSC with the Intel DTT UUID
 * b23ba85d-c8b7-3542-88de-8de2ffcfd698, so \_SB.IETM.DOSS stays 0. HP's
 * "no DTT driver" fallback \_SB.PC00.LPCB.EC0.DDPL (DSDT) then runs from
 * EC0._REG -> ECRI -> PRIT -> UDTS, from _Q06 (AC change), _Q0x and _WAK,
 * and programs the MMIO RAPL copy at MCHBAR+0x59A0/0x59A4 (\PPL1/\PPL2 in
 * the DSDT CPWR region) from the TM03/TM04 tables:
 *   ODV0=0x1C (28 W H-class), AC + battery (EC18=2), adapter EC14=15..64 W
 *   -> PL1 0x11*8 = 136 (17 W), PL2 0x19*8 = 200 (25 W)   <- measured 17 W / 25 W
 *   adapter >= 65 W -> PL1 25 W, PL2 60 W ; battery -> PL1 17 W, PL2 25/35 W
 * Windows: DTT sets DOSS=1, DDPL/PT04 become no-ops and DTT programs its
 * own GDDV policy instead (H28_UMA_AC: PL1 25-33 W, PL2 60 W; 45-64 W
 * adapter: PL1 17 W, PL2 35 W).
 *
 * This SSDT does what DTT's _OSC does to the fallback path (DOSS = 1, so
 * DDPL and PT04 stop re-writing the limits on AC/wake events) and writes
 * the MMIO limits once at _INI (covers the case where EC0._REG already ran).
 * Default values = the BIOS's own MSR 0x610 values (33 W / 60 W), so the
 * MMIO copy no longer undercuts the MSR. Units: 1/2^PWRU W (PWRU=3 -> 1/8 W).
 * On the 60 W charger a more cautious choice is PL1W=25, PL2W=45.
 * Side effect: limits no longer drop on battery (HP fallback would use 17 W).
 *
 * No _OSI guard on purpose: config.plist renames _OSI->XOSI in all tables,
 * and XOSI("Darwin") returns false. Under Windows DTT sets DOSS=1 itself and
 * overrides the MMIO values, so the SSDT is harmless there.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "HPPL", 0x00001000)
{
    External (\_SB.IETM.DOSS, IntObj)
    External (\PPL1, FieldUnitObj)
    External (\PL1E, FieldUnitObj)
    External (\PPL2, FieldUnitObj)
    External (\PL2E, FieldUnitObj)
    External (\PWRU, FieldUnitObj)

    Scope (\_SB)
    {
        Device (HPPL)
        {
            Name (PL1W, 33)     // sustained PL1, watts
            Name (PL2W, 60)     // burst PL2, watts

            Method (_STA, 0, NotSerialized)
            {
                Return (0x0B)   // present, enabled, not shown in UI
            }

            Method (SETL, 0, Serialized)
            {
                If (CondRefOf (\PPL1))
                {
                    Local0 = \PWRU                  // read only, never decrement
                    If (((Local0 == Zero) || (Local0 > 0x0A)))
                    {
                        Local0 = 0x03
                    }

                    \PPL1 = (PL1W << Local0)
                    \PL1E = One
                    \PPL2 = (PL2W << Local0)
                    \PL2E = One
                }
            }

            Method (_INI, 0, Serialized)
            {
                If (CondRefOf (\_SB.IETM.DOSS))
                {
                    \_SB.IETM.DOSS = One
                }

                SETL ()
            }
        }
    }
}
