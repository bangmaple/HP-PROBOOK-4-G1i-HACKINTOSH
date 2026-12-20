#!/bin/zsh
# Shows which ANV ICD the running Chrome GPU process loaded. PASS = libvulkan_intel_perf.dylib
pids=($(pgrep -f 'Google Chrome Helper.*--type=gpu-process'))
(( ${#pids} )) || { echo "no Chrome GPU process running"; exit 1; }
rc=1
for p in $pids; do
  libs=$(lsof -p $p 2>/dev/null | grep -o 'libvulkan_intel[_a-z]*\.dylib' | sort -u | tr '\n' ' ')
  echo "gpu-process $p: $libs"
  [[ $libs == *libvulkan_intel_perf.dylib* ]] && rc=0
done
(( rc == 0 )) && echo PASS || echo "FAIL: Chrome was started without XEMTL_ICD_LIB (quit it and start from Google Chrome (GPU))"
exit $rc
