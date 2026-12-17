/* EMULATOR-ONLY helper for acpiexec: preloads EC battery fields with FAKE values. NEVER put in an EFI.
 * acpiexec's EC region is plain memory, so a "stream" byte port returns the same byte on every read.
 * BSN 0x3039 = 12345 is a made-up test serial. */
DefinitionBlock ("", "SSDT", 2, "TEST", "BATSET", 0x00000003)
{
    External (_SB_.PC00.LPCB.EC0_.CBT_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDAT, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BSN_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BMF_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDN_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BTY_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BATP, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDC_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BFC_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BDV_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.BCC_, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.ECRG, IntObj)
    External (_SB_.PC00.LPCB.EC0_.ACPR, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.GACP, IntObj)
    External (_SB_.BAT0.XSTR, MethodObj)
    External (_SB_.BAT0.CHGS, MethodObj)
    External (_SB_.BAT0.CHGI, MethodObj)
    External (_SB_.PC00.LPCB.EC0_.INCH, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.IDIS, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.INAC, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.MAXC, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0_.PSSB, FieldUnitObj)

    /* charge-control sequence: prints mode, return code, and the EC fields after each step */
    Method (TCHG, 0, NotSerialized)
    {
        Debug = "CHGS initial"
        Debug = \_SB.BAT0.CHGS ()
        Debug = "CHGI(1)"
        Debug = \_SB.BAT0.CHGI (One)
        Debug = \_SB.BAT0.CHGS ()
        Debug = \_SB.PC00.LPCB.EC0.INCH
        Debug = \_SB.PC00.LPCB.EC0.IDIS
        Debug = \_SB.PC00.LPCB.EC0.INAC
        Debug = \_SB.PC00.LPCB.EC0.PSSB
        Debug = "CHGI(1) again"
        Debug = \_SB.BAT0.CHGI (One)
        Debug = "CHGI(0)"
        Debug = \_SB.BAT0.CHGI (Zero)
        Debug = \_SB.BAT0.CHGS ()
        Debug = \_SB.PC00.LPCB.EC0.PSSB
        Debug = "HP mode 4 set by someone else (MAXC=0xFA)"
        \_SB.PC00.LPCB.EC0.MAXC = 0xFA
        \_SB.PC00.LPCB.EC0.INCH = 0x02
        \_SB.PC00.LPCB.EC0.IDIS = One
        Debug = \_SB.BAT0.CHGS ()
        Debug = "CHGI(1) must refuse (1), CHGI(0) must not touch (0)"
        Debug = \_SB.BAT0.CHGI (One)
        Debug = \_SB.BAT0.CHGI (Zero)
        Debug = \_SB.BAT0.CHGS ()
    }

    Method (TSET, 0, NotSerialized)
    {
        \_SB.PC00.LPCB.EC0.ECRG = One
        \_SB.PC00.LPCB.EC0.BATP = One
        \_SB.PC00.LPCB.EC0.GACP = 0x07     /* make GBAP re-read BATP */
        \_SB.PC00.LPCB.EC0.BDC = 0x12E7     /* 4839 mAh */
        \_SB.PC00.LPCB.EC0.BFC = 0x120D
        \_SB.PC00.LPCB.EC0.BDV = 0x2D50     /* 11600 mV */
        \_SB.PC00.LPCB.EC0.BCC = 0x29       /* 41 cycles */
        \_SB.PC00.LPCB.EC0.CBT = 0x0BA0     /* 2976 dK = 24.45 C */
        \_SB.PC00.LPCB.EC0.BDAT = 0x5B5D    /* SBS date 2025-10-29 */
        \_SB.PC00.LPCB.EC0.BSN = 0x3039     /* fake serial 12345 */
        \_SB.PC00.LPCB.EC0.BMF = 0x53       /* 'S' */
        \_SB.PC00.LPCB.EC0.BDN = 0x48       /* 'H' */
        \_SB.PC00.LPCB.EC0.BTY = 0x4C       /* 'L' */
        \_SB.PC00.LPCB.EC0.ACPR = 0x3C      /* 60 W */
    }

    /* XSTR unit cases */
    Method (TSTR, 0, NotSerialized)
    {
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x53, 0x4D, 0x50, 0x00, 0x41, 0x41 })              /* "SMP" */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x4C, 0x49, 0x4F, 0x4E })                          /* "LION" */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x48, 0x4B, 0x30, 0x33, 0x20, 0x20, 0x00 })        /* "HK03" */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0xFF, 0xFF, 0xFF, 0xFF })                          /* "" */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x00, 0x00, 0x00, 0x00 })                          /* "" */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x41, 0x20, 0x20, 0x00 })                          /* "" (1 alnum) */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x4C, 0x47, 0x43, 0x09 })                          /* "" (ctrl char) */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x43, 0x65, 0x6C, 0x78, 0x70, 0x65, 0x72, 0x74,
                                            0x20, 0x45, 0x6E, 0x65, 0x72, 0x67, 0x79, 0x21 })  /* 16 chars, no NUL */
        Debug = \_SB.BAT0.XSTR ("333-AC-3F-A")                                                   /* "" (hex code) */
        Debug = \_SB.BAT0.XSTR (Buffer () { 0x52, 0x58, 0x30, 0x33, 0x30, 0x35, 0x36 })        /* "RX03056" */
        Debug = \_SB.BAT0.XSTR ("12345")                                                         /* "" (no letters) */
        Debug = \_SB.BAT0.XSTR ("LGC-SDI")                                                       /* "LGC-SDI" (G,S,I not hex) */
        Debug = \_SB.BAT0.XSTR ("LiP")                                                           /* "LiP" */
    }
}
