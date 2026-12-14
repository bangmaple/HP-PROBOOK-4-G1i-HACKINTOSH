#!/usr/bin/env bash
# Build a .logarchive from copied macOS diagnostics+uuidtext and parse it to CSV (mandiant macos-UnifiedLogs).
set -e
M=/mnt/c/Users/Administrator/hackintosh/maclogs
A=/tmp/mac.logarchive; rm -rf $A; mkdir -p $A
cp -r $M/private_var_db_diagnostics/. $A/
cp -r $M/private_var_db_uuidtext/. $A/
B=~/macos-UnifiedLogs/examples/target/release/unifiedlog_iterator
$B -m log-archive -i $A -f csv -o $M/unifiedlog.csv 2>&1 | tail -3
wc -l $M/unifiedlog.csv; head -1 $M/unifiedlog.csv
