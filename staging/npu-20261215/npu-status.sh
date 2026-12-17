#!/bin/zsh
# Read-only: show IntelNPUPoL state from the IORegistry (no root needed).
if ! ioreg -r -c IntelNPUPoL -w0 >/dev/null 2>&1 || [ -z "$(ioreg -r -c IntelNPUPoL -w0)" ]; then
  echo "IntelNPUPoL instance not present (kext not loaded, or boot-arg npupol not set, or -npupoloff)"
  kmutil showloaded --list-only 2>/dev/null | grep -i npupol || echo "kext not loaded"
  exit 0
fi
ioreg -r -c IntelNPUPoL -l -w0 | grep -E '"NPU-' | sed 's/^[ |]*//'
