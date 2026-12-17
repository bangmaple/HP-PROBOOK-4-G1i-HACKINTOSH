/*
 * Intel ACPI Component Architecture
 * AML/ASL+ Disassembler version 20200925 (64-bit version)
 * Copyright (c) 2000 - 2020 Intel Corporation
 * 
 * Disassembling to symbolic ASL+ operators
 *
 * Disassembly of SSDT-LIDWAKE.aml, Tue Dec 15 00:28:20 2026
 *
 * Original Table Header:
 *     Signature        "SSDT"
 *     Length           0x00000064 (100)
 *     Revision         0x02
 *     Checksum         0xE4
 *     OEM ID           "S0IX"
 *     OEM Table ID     "LIDWAKE"
 *     OEM Revision     0x00000000 (0)
 *     Compiler ID      "INTL"
 *     Compiler Version 0x20230628 (539166248)
 */
DefinitionBlock ("", "SSDT", 2, "S0IX", "LIDWAKE", 0x00000000)
{
    External (_SB_.LID_, DeviceObj)

    Scope (\_SB.LID)
    {
        Method (_PRW, 0, NotSerialized)  // _PRW: Power Resources for Wake
        {
            If (_OSI ("Darwin"))
            {
                Return (Package (0x02)
                {
                    0x6E, 
                    0x03
                })
            }

            Return (Package (0x02)
            {
                0x6E, 
                Zero
            })
        }
    }
}

