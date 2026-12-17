/*
 * SSDT-GPEMLC v2 (acpi-split-20261216; v1 = acpi-errfix-20261215 E2) - HP ProBook 4 G1i
 *
 * Needs OpenCore ACPI->Patch "acpi-split E2" (x2): in Scope (\_GPE) the module-level
 *   If (CondRefOf (GP1E)) { If (GP1E != Zero) { Method (_LC7 / _LA7) } }
 * become Scope (\_GPE) { ... Method (XLC7 / XLA7) }, so ACPICA 2016 (macOS) no longer runs
 * module-level code under the predefined name \_GPE (2 "\_GPE: return value" warnings).
 *
 * This table recreates \_GPE._LC7 / \_GPE._LA7 under the SAME firmware condition, calling the
 * original bodies. Intentionally NOT Darwin-gated: it replaces renamed firmware methods 1:1, so
 * every OS (Windows included) gets exactly the firmware GPE handlers.
 * v2: each method is created only if its rename applied (CondRefOf XLC7 / XLA7), so a BIOS
 * update that changes these bytes leaves the firmware methods alone and nothing is duplicated.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "GPEMLC", 0x00002000)
{
    External (_GPE.XLA7, MethodObj)    // 0 Arguments
    External (_GPE.XLC7, MethodObj)    // 0 Arguments
    External (GP1E, FieldUnitObj)

    If (CondRefOf (\_GPE.XLC7))
    {
        If (CondRefOf (\GP1E))
        {
            If ((\GP1E != Zero))
            {
                Method (\_GPE._LC7, 0, Serialized)  // _Lxx: Level-Triggered GPE
                {
                    \_GPE.XLC7 ()
                }
            }
        }
    }

    If (CondRefOf (\_GPE.XLA7))
    {
        If (CondRefOf (\GP1E))
        {
            If ((\GP1E != Zero))
            {
                Method (\_GPE._LA7, 0, NotSerialized)  // _Lxx: Level-Triggered GPE
                {
                    \_GPE.XLA7 ()
                }
            }
        }
    }
}
