#!/bin/zsh
# poll ITLAWDLLog ring N times, append decoded lines
out=$1; n=$2
for i in $(seq 1 $n); do
  ioreg -l -w0 -d1 | grep -o '"ITLAWDLLog" = <[0-9a-f]*>' | sed 's/.*<//; s/>//' | xxd -r -p >> $out
  echo >> $out
  sleep 0.2
done
