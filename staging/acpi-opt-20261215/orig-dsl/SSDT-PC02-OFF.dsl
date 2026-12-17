/*
 * Intel ACPI Component Architecture
 * AML/ASL+ Disassembler version 20200925 (64-bit version)
 * Copyright (c) 2000 - 2020 Intel Corporation
 * 
 * Disassembling to symbolic ASL+ operators
 *
 * Disassembly of SSDT-PC02-OFF.aml, Tue Dec 15 00:28:20 2026
 *
 * Original Table Header:
 *     Signature        "SSDT"
 *     Length           0x00000069 (105)
 *     Revision         0x02
 *     Checksum         0x49
 *     OEM ID           "HPHACK"
 *     OEM Table ID     "PC02OFF"
 *     OEM Revision     0x00001000 (4096)
 *     Compiler ID      "INTL"
 *     Compiler Version 0x20260408 (539362312)
 */
DefinitionBlock ("", "SSDT", 2, "HPHACK", "PC02OFF", 0x00001000)
{
    External (_SB_.PC02, DeviceObj)

    If (CondRefOf (\_SB.PC02))
    {
        Scope (\_SB.PC02)
        {
            Method (_STA, 0, NotSerialized)  // _STA: Status
            {
                If (_OSI ("Darwin"))
                {
                    Return (Zero)
                }

                Return (0x0F)
            }
        }
    }
}

