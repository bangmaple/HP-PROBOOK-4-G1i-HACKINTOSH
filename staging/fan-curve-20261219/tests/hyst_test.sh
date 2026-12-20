#!/bin/zsh
# Host self-check of fanHyst (the on/off hysteresis 1.2.0 uses for the EC fan table), extracted verbatim from SMCHPFan.inc.
set -e
SRC=${1:-$HOME/hackintosh/src/fan-curve/SMCHPSensors/SMCHPFan.inc}; T=$(mktemp -d)
sed -n '/^static void fanHyst/,/^}/p' "$SRC" > $T/hyst.inc
cat > $T/t.cpp <<'C'
#include <cstdint>
#include <cassert>
#include <cstdio>
static void absolutetime_to_nanoseconds(uint64_t a, uint64_t *ns) { *ns = a; }   // test clock: 1 tick = 1 ns
#include "hyst.inc"
int main() {
	bool h = false; int up = 0, dn = 0; uint64_t since = 0; const uint64_t S = 1000000000ULL;
	auto step = [&](int t, uint64_t now) { fanHyst(h, up, dn, since, t, 85, 75, 2, 3, 30, now); return h; };
	assert(!step(90, 0 * S));            // 1 sample >= 85: not yet
	assert(!step(80, 2 * S));            // dip resets the count
	assert(!step(86, 4 * S)); assert(step(88, 6 * S));   // 2 consecutive: on at t=6 s
	assert(step(70, 8 * S)); assert(step(70, 10 * S)); assert(step(70, 12 * S));   // 3 cool samples but < 30 s on: stays on
	assert(!step(70, 36 * S));           // 4th cool sample, 30 s after on: downN and minS both met -> off
	h = true; up = dn = 0; since = 0;
	assert(step(74, 40 * S)); assert(step(80, 42 * S)); assert(step(74, 44 * S)); assert(step(74, 46 * S)); assert(!step(74, 48 * S));   // warm sample resets
	puts("fanHyst OK");
}
C
clang++ -std=c++14 -I$T -o $T/t $T/t.cpp && $T/t; rm -rf $T
