/*
 * SSDT-GPEMLC (HP ProBook 4 G1i 14, BIOS 8DEA) - acpi-errfix-20261215 E2
 *
 * Boot log (ACPICA 20160930):
 *   ACPI Warning: \_GPE: Missing expected return value (nsrepair-311)
 *   ACPI Warning: \_GPE: Expected return object of type Integer (nspredef-381)
 *
 * The DSDT has two module-level blocks directly inside Scope (_GPE):
 *   If (CondRefOf (GP1E)) { If (GP1E != Zero) { Method (_LC7 ...) } }
 *   If (CondRefOf (GP1E)) { If (GP1E != Zero) { Method (_LA7 ...) } }
 * ACPICA 2016 runs module-level code as a temporary method attached to the
 * enclosing node and then validates its "return value" against the
 * predefined-name table using that node's name. The node is \_GPE, and _GPE is
 * also a predefined name (EC _GPE -> Integer), hence the two warnings.
 * The blocks themselves still run, so this is cosmetic.
 *
 * Fix: DSDT.aml (same-length byte edit, tools/dsdt_errfix.py --fix E2) turns
 * both Ifs into Scope (\_GPE) and renames the methods to XLC7 / XLA7, so the
 * DSDT has no module-level code under \_GPE. This SSDT re-creates _LC7 / _LA7
 * with the same GP1E condition from module-level code whose parent is the
 * root (not a predefined name), so behaviour is unchanged on every OS.
 * Compiled with iasl 20160930.
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "GPEMLC", 0x00001000)
{
    External (GP1E, FieldUnitObj)
    External (_GPE.XLC7, MethodObj)    // 0 Arguments
    External (_GPE.XLA7, MethodObj)    // 0 Arguments

    If (CondRefOf (\GP1E))
    {
        If ((\GP1E != Zero))
        {
            Method (\_GPE._LC7, 0, Serialized)  // TCSS PME wake (SocGpe SLC7)
            {
                \_GPE.XLC7 ()
            }

            Method (\_GPE._LA7, 0, NotSerialized)  // TCSS hot plug (SocGpe SLA7)
            {
                \_GPE.XLA7 ()
            }
        }
    }
}
