#!/bin/sh
# extract fanParseCurve from SMCHPFan.inc and run the host unit test
set -e; D=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d)
awk '/^static int fanParseCurve/{f=1} f{print} f&&/^}/{exit}' "$D/../SMCHPSensors/SMCHPFan.inc" > "$T/curve_fn.inc"
clang++ -std=c++14 -I"$T" "$D/curve_test.cpp" -o "$T/t" && "$T/t"; rm -rf "$T"
