DefinitionBlock ("", "DSDT", 2, "TEST", "MOCK", 1)
{
    Scope (\_SB)
    {
        Name (MODE, Zero)
        Name (NBTE, Package (0x02) { Package (0x15) { One, One, 4839, 4520, One }, Package (0x15) { One, One, 0, 0, One } })
        Name (NBST, Package (0x02) { Package (0x04) { Zero, Zero, 4418, 13136 }, Package (0x04) { Zero, Zero, 0, 0 } })
        Method (BTST, 1, Serialized) { Return (DerefOf (NBST [Arg0])) }
        Device (BAT0)
        {
            Name (_HID, EisaId ("PNP0C0A"))
            Method (_BST, 0, NotSerialized) { Return (BTST (Zero)) }
        }
        Method (T1, 0, Serialized)
        {
            Debug = \_SB.BAT0._BST ()
            DerefOf (NBST [Zero]) [Zero] = 0x02          // charging -> unchanged
            Debug = \_SB.BAT0._BST ()
            DerefOf (NBST [Zero]) [Zero] = Zero
            DerefOf (NBST [Zero]) [0x02] = 3000          // 66 % -> unchanged
            Debug = \_SB.BAT0._BST ()
        }
    }
}
