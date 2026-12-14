#!/usr/bin/env bash
# Functional test of usb/capture.sh on Linux: /opt -> temp dir, 2 iterations, 1 s sleep.
set -e
T=$(mktemp -d); mkdir -p $T/EFI $T/com.apple.recovery.boot; touch $T/capture.sh
sed -e "s#/opt#$T#g" -e 's/-lt 60/-lt 2/' -e 's#/bin/sleep 15#sleep 1#' -e 's#/bin/sleep 1$#sleep 3#' \
    /mnt/c/Users/Administrator/hackintosh/usb/capture.sh > $T/capture.sh
sh $T/capture.sh >/dev/null; sleep 4
ls $T/macos-boot-log; cat $T/macos-boot-log/status.txt
[ -s $T/macos-boot-log/dmesg.txt ] || [ -f $T/macos-boot-log/dmesg.txt ] && echo "dmesg file OK"
grep -q "capture finished" $T/macos-boot-log/status.txt && echo "loop completed OK"
rm -rf $T
