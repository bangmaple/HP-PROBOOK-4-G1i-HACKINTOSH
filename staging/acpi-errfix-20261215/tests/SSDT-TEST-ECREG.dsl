/* TEST ONLY (acpiexec, no AE_APPLE_EC8): XTLB (Darwin, 8-bit reads) must give the same
 * LB1/LB2 as the firmware ITLB (16-bit BFC) for any BFC. Never install. */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "TSTECRG", 0x00000001)
{
    External (_SB_.PC00.LPCB.EC0_.BFC_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.LB1_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.LB2_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.ECRG, IntObj)
    External (_SB_.PC00.LPCB.EC0_.ITLB, MethodObj)
    External (_SB_.PC00.LPCB.EC0_.XTLB, MethodObj)
    Method (\TECR, 1, Serialized)
    {
        \_SB.PC00.LPCB.EC0.BFC = Arg0
        \_SB.PC00.LPCB.EC0.ECRG = One
        \_SB.PC00.LPCB.EC0.ITLB ()
        Local1 = \_SB.PC00.LPCB.EC0.LB1
        Local2 = \_SB.PC00.LPCB.EC0.LB2
        \_SB.PC00.LPCB.EC0.LB1 = Zero
        \_SB.PC00.LPCB.EC0.LB2 = Zero
        \_SB.PC00.LPCB.EC0.XTLB ()
        Local3 = \_SB.PC00.LPCB.EC0.LB1
        Local4 = \_SB.PC00.LPCB.EC0.LB2
        /* 0xMM_AABB_CCDD: MM = 1 if match, AA/BB = ITLB LB1/LB2, CC/DD = XTLB LB1/LB2 */
        Local0 = Zero
        If ((Local1 == Local3) && (Local2 == Local4)) { Local0 = One }
        Return ((Local0 << 0x20) | (Local1 << 0x18) | (Local2 << 0x10) | (Local3 << 0x08) | Local4)
    }
}
