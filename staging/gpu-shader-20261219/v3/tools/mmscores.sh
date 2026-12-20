#!/bin/bash
# mmscores.sh PREFIX: MotionMark scores (and +-) from measurements/PREFIX-*-{Design,Suits,Images}.txt
cd "$(dirname "$0")/../measurements"
for f in $1-*-Design.txt $1-*-Suits.txt $1-*-Images.txt; do [ -f "$f" ] || continue
  echo "$f $(grep -o 'version development [0-9.]* @ [0-9]*fps Score profile: Slope Flat Windowed Windowed Strict [-+0-9.%]* / [-+0-9.%]*' "$f" | head -1 | awk '{print $3, $13, $14, $15}')"
done
