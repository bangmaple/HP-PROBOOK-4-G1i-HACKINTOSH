/*
 * SSDT-HPBATS v3: battery information for SMCBatteryManager (VirtualSMC 1.3.9), HP ProBook 4 G1i 14.
 * Extends v2 (compat-audit-20261215/battery-sensors). Everything new is Darwin-gated.
 *
 * v2 (unchanged):
 * - CBSS[0] Temperature: EC CBT (@0xE0, 16-bit, deci-Kelvin; HP's own GBTI does (CBT-0xAAC)/10 = degC).
 * - CBIS[1] ManufactureDate: EC BDAT (@0xCB, 16-bit SBS date). Config 0x00010003.
 *   Guards: temperature only if 2532..3700 dK, date only if not 0/0xFFFF, else 0xFFFFFFFF.
 *
 * v3 (new): \_SB.BAT0.BTIX shadows \_SB.BTIX for BAT0 only.
 * HP's BAT0._BIX is "Return (BTIX (Zero))" with an unprefixed NameSeg (DSDT bytes
 * A4 42 54 49 58 00), so ACPI search rules find \_SB.BAT0.BTIX before \_SB.BTIX. No DSDT
 * edit and no OC rename are needed; BAT1 (_STA = 0) still calls \_SB.BTIX.
 * Under Darwin it returns a copy of HP's _BIX package with:
 *   [0x11] Serial  : HP's "<SBS serial> YYYY/MM/DD" (EC0.GBSS) cut at the first space -> "<SBS serial>".
 *   [0x10] Model   : EC BDN stream  (7 bytes, SBS DeviceName)       if printable, else HP's "Primary".
 *   [0x12] Type    : EC BTY stream  (4 bytes, SBS DeviceChemistry)  if printable, else HP's "LIon".
 *   [0x13] OEM     : EC BMF stream  (<=16 bytes, SBS ManufacturerName) if printable, else "Hewlett-Packard".
 * The EC strings are read once (after _REG, under ECMX, BSEL = 0) in the same order HP's WMI GBTI
 * reads them (BMF, CTLB, BDN, BTY); the CTLB (CT label) bytes are read only to keep that order and
 * are discarded, never stored or returned. HP's NBTE package is not modified.
 * Other OS: \_SB.BAT0.BTIX returns \_SB.BTIX (Arg0) unchanged.
 * v3.1: XSTR also requires >= 2 letters and rejects dash-separated hex codes such as HP's SBS
 *   ManufacturerName "333-AC-3F-A" (HP supplier code, seen on the 16:40 boot) -> keeps "Hewlett-Packard".
 *   DeviceName "RX03056" (RX03 pack, 056 = 56 Wh) still passes.
 * v3.2: \_SB.AC.ACWT (Darwin only) returns the adapter rating in watts from EC ACPR (@0xF9, 16-bit,
 *   the value HP's EC12/LACW uses for its power limits), or 0 if not available / out of 5..250 W.
 *   SMCBatteryManager 1.3.10d3+ evaluates it for ACID watts, the PDTR clamp and VD0R/ID0R.
 * v3.3: \_SB.BAT0.CHGS / CHGI (Darwin only): charge inhibit for SMCBatteryManager 1.3.10d5 (BCLM/CH0B/CH0C),
 *   implemented ONLY through HP's own WMI battery-control methods EC0.GBTC / EC0.SBTC (WMIV.WGBC/WSBC):
 *   HP mode 1 for battery 0 (INAC=0 INCH=2 IDIS=1 MAXC=0) = charge inhibit, mode 0 = normal (HP default).
 *   CHGI never overrides another HP mode (2..5, e.g. set by HP tools) and only undoes its own mode 1.
 *   INAC (AC off / forced discharge, mode 2) is never used.
 * Compiled with iasl 20160930 (macOS AppleACPIPlatform's ACPICA version).
 */
DefinitionBlock ("", "SSDT", 2, "HACK", "HPBATS", 0x00030003)
{
    External (_SB_.BAT0, DeviceObj)
    External (_SB_.BTIX, MethodObj)    // 1 Arguments
    External (_SB_.PC00.LPCB.EC0_.ECMX, MutexObj)
    External (_SB_.PC00.LPCB.EC0_.ECRG, IntObj)
    External (_SB_.PC00.LPCB.EC0_.BSEL, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.CBT_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDAT, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BMF_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.CTLB, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDN_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BTY_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.ACPR, FieldUnitObj)
    External (_SB_.AC__, DeviceObj)
    External (_SB_.PC00.LPCB.EC0_.GBTC, MethodObj)    // 0 Arguments
    External (_SB_.PC00.LPCB.EC0_.SBTC, MethodObj)    // 3 Arguments

    Scope (\_SB.BAT0)
    {
        Method (CBIS, 0, Serialized)
        {
            Local0 = Package (0x08) { 0x00010003, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
                                      0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF }
            If (_OSI ("Darwin") && \_SB.PC00.LPCB.EC0.ECRG)
            {
                Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
                \_SB.PC00.LPCB.EC0.BSEL = Zero
                Local1 = \_SB.PC00.LPCB.EC0.BDAT
                Release (\_SB.PC00.LPCB.EC0.ECMX)
                If ((Local1 != Zero) && (Local1 != 0xFFFF))
                {
                    Local0 [One] = Local1
                }
            }
            Return (Local0)
        }

        Method (CBSS, 0, Serialized)
        {
            Local0 = Package (0x08) { 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
                                      0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF }
            If (_OSI ("Darwin") && \_SB.PC00.LPCB.EC0.ECRG)
            {
                Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
                \_SB.PC00.LPCB.EC0.BSEL = Zero
                Local1 = \_SB.PC00.LPCB.EC0.CBT
                Release (\_SB.PC00.LPCB.EC0.ECMX)
                If ((Local1 >= 0x09E4) && (Local1 <= 0x0E74))
                {
                    Local0 [Zero] = Local1
                }
            }
            Return (Local0)
        }

        /* v3: cached EC strings ("" = not available) */
        Name (XRDY, Zero)
        Name (XDNM, "")
        Name (XCHM, "")
        Name (XMFR, "")

        /*
         * Bytes -> String. Stops at the first NUL; trailing spaces trimmed. Returns "" if any byte
         * before the NUL is outside 0x20..0x7E, if fewer than 2 letters (A-Z, a-z) are present, or if it
         * contains a dash and only hex digits/dashes/spaces (a code like "333-AC-3F-A", not a name).
         */
        Method (XSTR, 1, Serialized)
        {
            Local0 = SizeOf (Arg0)
            Local1 = Buffer ((Local0 + One)) {}
            Local2 = Zero     /* index */
            Local3 = Zero     /* length up to the last non-space */
            Local4 = Zero     /* dashes */
            Local6 = Zero     /* letters */
            Local7 = Zero     /* chars other than hex digit, dash, space */
            While (Local2 < Local0)
            {
                Local5 = DerefOf (Arg0 [Local2])
                If (Local5 == Zero)
                {
                    Break
                }

                If ((Local5 < 0x20) || (Local5 > 0x7E))
                {
                    Return ("")
                }

                Local1 [Local2] = Local5
                If (Local5 != 0x20)
                {
                    Local3 = (Local2 + One)
                }

                If (((Local5 >= 0x41) && (Local5 <= 0x5A)) ||
                    ((Local5 >= 0x61) && (Local5 <= 0x7A)))
                {
                    Local6++
                }

                If (Local5 == 0x2D)
                {
                    Local4++
                }
                ElseIf (!((((Local5 >= 0x30) && (Local5 <= 0x39)) ||
                           ((Local5 >= 0x41) && (Local5 <= 0x46))) ||
                          (((Local5 >= 0x61) && (Local5 <= 0x66)) || (Local5 == 0x20))))
                {
                    Local7++
                }

                Local2++
            }

            If (Local6 < 0x02)
            {
                Return ("")
            }

            If (Local4 && !Local7)
            {
                Return ("")   /* dash-separated hex code, not a name */
            }

            Local1 [Local3] = Zero
            Return (ToString (Local1, Ones))
        }

        /* Read BMF/BDN/BTY once (HP GBTI order); needs ECRG (EC _REG done) */
        Method (XRDE, 0, Serialized)
        {
            If (XRDY || !\_SB.PC00.LPCB.EC0.ECRG)
            {
                Return (Zero)
            }

            Local0 = Buffer (0x10) {}
            Local1 = Buffer (0x07) {}
            Local2 = Buffer (0x04) {}
            Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
            \_SB.PC00.LPCB.EC0.BSEL = Zero
            Local3 = Zero
            Local4 = \_SB.PC00.LPCB.EC0.BMF
            While ((Local3 < 0x10) && (Local4 != Zero))
            {
                Local0 [Local3] = Local4
                Local3++
                Local4 = \_SB.PC00.LPCB.EC0.BMF
            }

            Local3 = Zero
            While (Local3 < 0x10)
            {
                Local4 = \_SB.PC00.LPCB.EC0.CTLB   /* discarded */
                Local3++
            }

            Local4 = Zero
            Local3 = Zero
            While (Local3 < 0x07)
            {
                Local1 [Local3] = \_SB.PC00.LPCB.EC0.BDN
                Local3++
            }

            Local3 = Zero
            While (Local3 < 0x04)
            {
                Local2 [Local3] = \_SB.PC00.LPCB.EC0.BTY
                Local3++
            }

            Release (\_SB.PC00.LPCB.EC0.ECMX)
            XMFR = XSTR (Local0)
            XDNM = XSTR (Local1)
            XCHM = XSTR (Local2)
            XRDY = One
            Return (One)
        }

        /* v3.3: HP battery-control mode of battery 0 (0 normal, 1 charge inhibit, 2..5 other HP modes), 0xFF = n/a */
        Method (CHGS, 0, Serialized)
        {
            If (!_OSI ("Darwin"))
            {
                Return (0xFF)
            }

            Local0 = \_SB.PC00.LPCB.EC0.GBTC ()
            If (DerefOf (Local0 [Zero]) != Zero)
            {
                Return (0xFF)
            }

            Local1 = DerefOf (Local0 [One])
            Return (DerefOf (Local1 [Zero]))
        }

        /*
         * v3.3: Arg0 = 1 inhibit charging (HP mode 1), 0 back to normal (HP mode 0).
         * Returns 0 done/no change needed, 1 refused (another HP mode is active), 2 HP method error, 0xFF n/a.
         */
        Method (CHGI, 1, Serialized)
        {
            If (!_OSI ("Darwin"))
            {
                Return (0xFF)
            }

            Local0 = CHGS ()
            If (Local0 == 0xFF)
            {
                Return (0xFF)
            }

            If (Arg0)
            {
                If (Local0 == One)
                {
                    Return (Zero)
                }

                If (Local0 != Zero)
                {
                    Return (One)
                }

                Local1 = \_SB.PC00.LPCB.EC0.SBTC (Zero, Zero, Buffer (0x02) { 0x00, 0x01 })
            }
            Else
            {
                If (Local0 != One)
                {
                    Return (Zero)
                }

                Local1 = \_SB.PC00.LPCB.EC0.SBTC (Zero, Zero, Buffer (0x02) { 0x00, 0x00 })
            }

            If (DerefOf (Local1 [Zero]) != Zero)
            {
                Return (0x02)
            }

            Return (Zero)
        }

        /* Shadows \_SB.BTIX for BAT0._BIX (see header) */
        Method (BTIX, 1, Serialized)
        {
            Local0 = \_SB.BTIX (Arg0)
            If (!_OSI ("Darwin"))
            {
                Return (Local0)
            }

            If (ObjectType (Local0) != 0x04)
            {
                Return (Local0)
            }

            If (SizeOf (Local0) != 0x15)
            {
                Return (Local0)
            }

            Local3 = DerefOf (Local0 [0x11])
            If (ObjectType (Local3) != 0x02)
            {
                Return (Local0)
            }

            Local6 = SizeOf (Local3)
            If (Local6 == Zero)
            {
                Return (Local0)   /* HP's "no battery" package */
            }

            Local1 = Package (0x15) {}
            Local2 = Zero
            While (Local2 < 0x15)
            {
                Local1 [Local2] = DerefOf (Local0 [Local2])
                Local2++
            }

            /* Serial: "<serial> YYYY/MM/DD" -> "<serial>" */
            Local4 = ToBuffer (Local3)
            Local5 = Zero
            While (Local5 < Local6)
            {
                If (DerefOf (Local4 [Local5]) == 0x20)
                {
                    Break
                }

                Local5++
            }

            If ((Local5 > Zero) && (Local5 < Local6))
            {
                Local1 [0x11] = Mid (Local3, Zero, Local5)
            }

            XRDE ()
            If (SizeOf (XDNM))
            {
                Local1 [0x10] = XDNM
            }

            If (SizeOf (XCHM))
            {
                Local1 [0x12] = XCHM
            }

            If (SizeOf (XMFR))
            {
                Local1 [0x13] = XMFR
            }

            Return (Local1)
        }
    }

    Scope (\_SB.AC)
    {
        /* v3.2: adapter rating in watts for SMCBatteryManager (0 = unknown) */
        Method (ACWT, 0, Serialized)
        {
            Local0 = Zero
            If (_OSI ("Darwin") && \_SB.PC00.LPCB.EC0.ECRG)
            {
                Acquire (\_SB.PC00.LPCB.EC0.ECMX, 0xFFFF)
                Local0 = \_SB.PC00.LPCB.EC0.ACPR
                Release (\_SB.PC00.LPCB.EC0.ECMX)
                If ((Local0 < 0x05) || (Local0 > 0xFA))
                {
                    Local0 = Zero
                }
            }

            Return (Local0)
        }
    }
}
