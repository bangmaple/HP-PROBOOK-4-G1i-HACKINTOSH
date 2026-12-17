#!/bin/bash
# wake-ssdt-gen.sh — check lid and power-button wake from Deep Idle and, where
# a table would help, write the matching SSDT for this machine:
#   SSDT-LID-PRW0   lid device with a _PRW macOS doesn't arm (PRW0 on the EC GPE)
#   SSDT-LIDWAKE    lid device without a _PRW (a _PRW on the EC GPE)
#   SSDT-PBTN-PRW0  control-method power button whose GPE isn't armed
# Reads S0ixStandby's properties (0.6.29+: "Lid device", "Power button device").
#
# Best after this test: sleep with the lid closed, open it (if it doesn't wake,
# press the power button), then run this. The script can then tell whether
# the lid event came through the EC.
#
#   ./wake-ssdt-gen.sh [output dir]           (default ./wake-ssdt)
#   IOREG_FILE=saved.txt ./wake-ssdt-gen.sh   (a saved "ioreg -rd1 -c S0ixStandby -w0")
set -u
OUT=${1:-./wake-ssdt}
if [ -n "${IOREG_FILE:-}" ]; then P=$(cat "$IOREG_FILE"); else P=$(ioreg -rd1 -c S0ixStandby -w0); fi
[ -z "$P" ] && { echo "S0ixStandby isn't loaded (ioreg -c S0ixStandby is empty)."; exit 1; }

prop() { printf '%s\n' "$P" | grep -m1 "\"$1\" = " | sed -E 's/^[^=]*= //; s/^"//; s/"$//; s/\\\\/\\/g'; }
hexnorm() { printf '0x%x' "$(( $1 ))"; }      # 0x6E / 0x06e -> 0x6e

LID=$(prop "Lid device"); PBD=$(prop "Power button device"); PB=$(prop "Power button")
ECW=$(prop "EC wake"); ARMED=$(prop "Wake GPEs armed during halt")
SRC=$(prop "Last wake source"); ECN=$(prop "EC wakes"); PM1=$(prop "PM1_EN during halt")

EC=$(printf '%s' "$ECW" | grep -oE 'EC GPE 0x[0-9a-fA-F]+' | grep -oE '0x[0-9a-fA-F]+')
[ -n "$EC" ] && EC=$(hexnorm "$EC")
armed() { # is GPE $1 in "Wake GPEs armed during halt"?
	local g; for g in $(printf '%s' "$ARMED" | grep -oE '0x[0-9a-fA-F]+'); do
		[ "$(hexnorm "$g")" = "$(hexnorm "$1")" ] && return 0; done; return 1; }
gpe_of() { printf '%s' "$1" | grep -oE "$2 GPE 0x[0-9a-fA-F]+" | grep -oE '0x[0-9a-fA-F]+'; }
has() { printf '%s' "$1" | grep -qE "$2 (GPE|present)"; }

echo "== inputs =="
echo "Lid device:                  ${LID:-not found (needs S0ixStandby 0.6.29+, or no PNP0C0D device)}"
echo "Power button:                ${PB:-?}"
echo "Power button device:         ${PBD:-none}"
echo "EC GPE:                      ${EC:-not found}"
echo "Wake GPEs armed during halt: ${ARMED:-not recorded}"
echo "Last wake source:            ${SRC:-not recorded}"
echo "EC wakes:                    ${ECN:-?}"
echo "PM1_EN during halt:          ${PM1:-not recorded}"
echo

if [ -z "$ARMED" ] || printf '%s' "$SRC" | grep -q 'not recorded'; then
	echo "No Deep Idle halt recorded since boot: sleep once (lid test above), then run this again."
	exit 0
fi

mkdir -p "$OUT"
WROTE=()
ec_seen() { printf '%s' "$SRC" | grep -q '(EC)'; }
note_ec() {
	if ec_seen; then echo "  The last wake latched the EC GPE ($EC): the event came through the EC."
	else echo "  Not confirmed: the last wake didn't latch the EC GPE. Do the lid (or button) test above and"
	     echo "  run this again; if the EC GPE never shows up, the event isn't an EC event and this table won't help."
	fi; }
header() { # $1 name, $2 what
	cat <<EOF
/*
 * $1 for this machine, written by macos/wake-ssdt-gen.sh (S0ixStandby).
 * $2
 * Side effect: any EC event (battery, AC, charging, thermal) can then wake the
 * machine. Test on battery first, then on AC while charging, and watch
 * "Since boot ... dark wakes" in s0ix-status.sh. Not for the HP EliteBook
 * 840 G8 (EC dark wakes led to GFX0 hangs there).
 */
EOF
}
compile() {
	if command -v iasl >/dev/null 2>&1; then
		iasl -p "${1%.dsl}" "$1" >/dev/null 2>&1 && echo "  compiled: ${1%.dsl}.aml" || echo "  iasl failed: run iasl $1 to see why"
	else echo "  compile with: iasl $1"; fi
	WROTE+=("$1"); }

echo "== lid =="
if [ -z "$LID" ]; then
	echo "No lid device reported; nothing to do."
else
	LPATH=${LID%%:*}
	LPRW=$(gpe_of "$LID" "_PRW"); LPRW0=$(gpe_of "$LID" "PRW0")
	if has "$LID" "PRW0"; then
		echo "$LPATH already has a PRW0 (${LPRW0:-GPE block}); armed during the halt: $( [ -n "$LPRW0" ] && armed "$LPRW0" && echo yes || echo no)."
	elif [ -n "$LPRW" ] && armed "$LPRW"; then
		echo "$LPATH: its _PRW GPE $LPRW is armed during the halt; lid wake should work without a table."
	elif [ -z "$EC" ]; then
		echo "$LPATH: no EC GPE found (set s0ixecgpe=0xNN if the EC has one); can't write a table."
	elif armed "$EC"; then
		echo "$LPATH: the EC GPE $EC is already armed during the halt; a table wouldn't add anything."
	elif has "$LID" "_PRW"; then
		echo "$LPATH: _PRW ${LPRW:-GPE block} isn't armed for Deep Idle -> SSDT-LID-PRW0 (PRW0 on EC GPE $EC)."
		note_ec
		F="$OUT/SSDT-LID-PRW0.dsl"
		{ header "SSDT-LID-PRW0" "PRW0 on $LPATH: AppleACPIPlatform arms EC GPE $EC for S0 wake (no _PRW rename)."
		  cat <<EOF
DefinitionBlock ("", "SSDT", 2, "S0IX", "LIDPRW0", 0x00000001)
{
    External ($LPATH, DeviceObj)

    Scope ($LPATH)
    {
        Name (PRW0, Package (0x02) { $EC, 0x03 })
    }
}
EOF
		} > "$F"; echo "  wrote $F"; compile "$F"
	else
		echo "$LPATH has no _PRW -> SSDT-LIDWAKE (a _PRW on EC GPE $EC)."
		note_ec
		F="$OUT/SSDT-LIDWAKE.dsl"
		{ header "SSDT-LIDWAKE" "A _PRW on $LPATH (it has none) pointing at EC GPE $EC."
		  cat <<EOF
DefinitionBlock ("", "SSDT", 2, "S0IX", "LIDWAKE", 0x00000000)
{
    External ($LPATH, DeviceObj)

    Scope ($LPATH)
    {
        Method (_PRW, 0, NotSerialized)
        {
            If (_OSI ("Darwin"))
            {
                Return (Package (0x02) { $EC, 0x03 })
            }

            Return (Package (0x02) { $EC, Zero })
        }
    }
}
EOF
		} > "$F"; echo "  wrote $F"; compile "$F"
	fi
fi
echo

echo "== power button =="
PWRBTN_OFF=$(printf '%s' "$PM1" | grep -q 'PWRBTN_EN OFF' && echo 1)
BY_FLAG=$(printf '%s' "$PM1" | grep -q 'set by -s0ixpwrbtnwake' && echo 1)
if printf '%s' "$PB" | grep -q '^fixed feature'; then
	if [ -n "$PWRBTN_OFF" ] && [ -z "$BY_FLAG" ]; then echo "Fixed-feature button with PWRBTN_EN off during the halt: add -s0ixpwrbtnwake."
	else echo "Fixed-feature button, PWRBTN_EN on during the halt: no table needed."; fi
elif printf '%s' "$PB" | grep -q '^control method'; then
	if [ -n "$PWRBTN_OFF" ] && [ -z "$BY_FLAG" ]; then
		echo "Control-method button, PWRBTN_EN off during the halt: try -s0ixpwrbtnwake first"
		echo "(on some machines the button also sets the fixed PWRBTN_STS; ThinkPad L13 Yoga Gen 4)."
	fi
	if [ -z "$PBD" ]; then echo "No PNP0C0C device reported."
	else
		BPATH=${PBD%%:*}; BPRW=$(gpe_of "$PBD" "_PRW")
		if has "$PBD" "PRW0"; then echo "$BPATH already has a PRW0."
		elif [ -n "$BPRW" ] && armed "$BPRW"; then echo "$BPATH: its _PRW GPE $BPRW is armed; no table needed."
		elif printf '%s' "$SRC" | grep -q 'PWRBTN'; then echo "$BPATH: the last wake was PWRBTN; no table needed."
		elif [ -n "$EC" ] && ! armed "$EC"; then
			echo "$BPATH: _PRW ${BPRW:-?} isn't armed -> candidate SSDT-PBTN-PRW0 (PRW0 on EC GPE $EC)."
			echo "  Use it only if -s0ixpwrbtnwake doesn't help and a press latches the EC GPE (Last wake source '(EC)')."
			F="$OUT/SSDT-PBTN-PRW0.dsl"
			{ header "SSDT-PBTN-PRW0" "PRW0 on $BPATH: AppleACPIPlatform arms EC GPE $EC for S0 wake."
			  cat <<EOF
DefinitionBlock ("", "SSDT", 2, "S0IX", "PBTNPRW0", 0x00000001)
{
    External ($BPATH, DeviceObj)

    Scope ($BPATH)
    {
        Name (PRW0, Package (0x02) { $EC, 0x03 })
    }
}
EOF
			} > "$F"; echo "  wrote $F"; compile "$F"
		else echo "$BPATH: nothing to generate."
		fi
	fi
else
	echo "Power button type not reported."
fi
echo

if [ ${#WROTE[@]} -gt 0 ]; then
	echo "Add the .aml to EFI/OC/ACPI and config.plist ACPI > Add (next to SSDT-DEEPIDLE) and reboot. Then check"
	for f in "${WROTE[@]}"; do
		case "$f" in
		*LIDWAKE*) echo "  SSDT-LIDWAKE: \"acpi-wake-gpe\" on the lid device (it now has a _PRW);";;
		*) echo "  $(basename "${f%.dsl}"): \"acpi-wake-s0-gpe\" on the device (the PRW0);";;
		esac
	done
	echo "(ioreg -p IOACPIPlane -lw0), that the GPE shows in \"Wake GPEs armed during halt\", and soak on"
	echo "battery and on AC (see the side effect above). -s0ixecwake isn't needed with a PRW0 table."
else
	rmdir "$OUT" 2>/dev/null
fi
