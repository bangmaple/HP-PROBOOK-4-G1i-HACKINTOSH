# boot-flicker-20261215: Apple-logo progress bar flickers during boot

**Status:** staged, not applied. This is a config change only, written to `EFI/OC` and `EFI/OCXE`. No kext is involved.

## When the flicker happens (proven from logs)

**The logo screen is boot.efi, before the kernel starts.**
- The kernel runs with `-v` (`kern.bootargs` contains `-v`). With `-v` the kernel shows text, not the logo.
- The OpenCore log `opencore-2026-12-15-115249.txt` shows the order:
  - boot.efi starts at 02:97 (`EB|LOG:INIT`);
  - it loads the kernel collections and draws the progress bar;
  - it calls ExitBootServices at 04:64.
- The kernel starts at 18:52:55, about 1 s later.

**XeGfx cannot be the cause.**
- XeGfx loads at 18:53:01. Its first display action, the K2 modeset, runs from 18:53:03.4 to 18:53:05.1.
- That is about 8 s after the logo screen ended.

## Most likely cause (inferred, not proven)

OpenCore has `Misc/Debug/Target = 67` (0x43 = enable | **onscreen** | file) with `AppleDebug = true`.
- `AppleDebug` routes boot.efi's own log into OpenCore's log.
- Target bit 0x02 prints every log line on the console.
- OpenCore's builtin renderer draws that text in graphics mode, because `IgnoreTextInGraphics = false`.
- So OpenCore keeps drawing on the screen while boot.efi draws the logo and progress bar. That window has 99 `AAPL:` and 91 `OCAK:` lines.
- Each line repaints over the boot.efi picture, which would look like flicker that follows the progress.

## Fix

`apply-boot-flicker-fix.sh` changes `Target` from 67 to 65.
- The log file on OCBOOT and `AppleDebug` are kept; only the onscreen copy goes.
- It backs up both configs to `~/hackintosh/backups/config-<OC|OCXE>-bootflicker-<ts>.plist` first, then runs `ocvalidate`.
- A trial on a copy of `EFI/OC/config.plist` validated with no issues.

## Install (you)

`bash ~/hackintosh/usb/boot-flicker-20261215/apply-boot-flicker-fix.sh`, then reboot and watch the logo.
- No sudo is needed.
- `OCSAFE` and `OCGOP` are not touched.

## If it still flickers

Next A/B, one per boot, both in UEFI/Output:
1. `IgnoreTextInGraphics = true`.
2. `DirectGopRendering = true`.

## Rollback

`bash apply-boot-flicker-fix.sh --rollback`, then reboot.

## Unrelated to the text corruption

The half-drawn text in normal use is a WindowServer/Metal problem. It is covered in `../text-glitch-20261215`. The logo screen runs before macOS exists, so the two do not share a cause.
