/* TEST ONLY (acpiexec): GNVS is zero-filled in the emulator; set GP1E = 1 at module level so
 * that SSDT-GPEMLC (loaded after this table) takes its GP1E != 0 path. Never install. */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "TSTGP1E", 0x00000001)
{
    External (GP1E, FieldUnitObj)
    If (One) { \GP1E = One }
}
