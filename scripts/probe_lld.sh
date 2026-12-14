#!/usr/bin/env bash
ls /usr/bin | grep -E '^(ld64\.lld|ld\.lld|lld)' 
ld64.lld --help 2>&1 | grep -iE 'kext|bundle|static|^ +-r ' | head
