#!/bin/bash
# matrix.sh ROUNDS TAGPREFIX: alternating A/B/C rounds in Chrome 159 (user flags, local mirrors on 127.0.0.1:8765):
# bloom fps, bloom GPU ms/frame (INTEL_MEASURE), MotionMark Design/Suits/Images ramp, Aquarium 30000 fps.
H=$(cd "$(dirname "$0")/.." && pwd); M=$H/measurements; R=${1:-2}; P=${2:-mx}
V2=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
V3=$HOME/hackintosh/src/gpu-shader-v3/dev/out/libvulkan_intel_perf.dylib
DG=$HOME/hackintosh/src/gpu-shader-v3/diag/out/libvulkan_intel_perf.dylib
MMU() { echo "http://127.0.0.1:8765/mm/developer.html?suite-name=MotionMark&test-name=$1&controller=ramp&test-interval=30&display=minimal&tiles=big&frame-rate=60&system-frame-rate=60&time-measurement=performance&warmup-length=2000&warmup-frame-count=30&first-frame-minimum-length=0"; }
RD="DYLD_INSERT_LIBRARIES=$H/tools/xemtlredir.dylib XEMTL_REDIRECT"; XO=$HOME/hackintosh/src/gpu-shader-v3/xemtl/out
cfg() { case $1 in
  s2) echo "XEMTL_ICD_LIB=$V2 $RD=$HOME/hackintosh/src/gpu-shader-v3/xemtl-4acde32e";;
  r2) echo "XEMTL_ICD_LIB=$V2 $RD=$XO/XeMTLDriver.roots";;
  a3) echo "XEMTL_ICD_LIB=$V3 $RD=$XO/XeMTLDriver.all";; v2) echo "XEMTL_ICD_LIB=$V2";; v3) echo "XEMTL_ICD_LIB=$V3";; v3fl) echo "XEMTL_ICD_LIB=$DG ANV_TEST_HIZ1=1 ANV_TEST_FMTLIST=1";; esac; }
for r in $(seq $R); do for c in ${CFGS:-v2 v3 v3fl}; do
  E=$(cfg $c); T=$P-$c-$r
  env $E bash $H/tools/c159.sh $M/$T-bloom.txt http://127.0.0.1:8765/examples/webgl_postprocessing_unreal_bloom.html 16
  echo "$T bloom fps: $(grep ' top ' $M/$T-bloom.txt | tail -8 | awk '{s+=$3;n++} END{printf "%.1f", s/n}')  GT: $(sysctl -n debug.xegfx_gt 2>/dev/null | awk '{print $4}')"
  [ -n "$MEASURE" ] && { L=${E#XEMTL_ICD_LIB=}; L=${L%% *}; X=${E#XEMTL_ICD_LIB=$L}; bash $H/tools/bloomgpu.sh $T-bgpu $L $X | head -1 | sed "s/^/$T bloom /"; }
  for t in ${MMTESTS:-Design Suits Images}; do
    RESULT=1 env $E bash $H/tools/c159.sh $M/$T-$t.txt "$(MMU $t)" 42
    echo "$T $t: $(grep -o 'version development [0-9.]* @ [0-9]*fps [-+0-9.%]* / [-+0-9.%]*' $M/$T-$t.txt | head -1)"
  done
  env $E bash $H/tools/c159.sh $M/$T-aq.txt "http://127.0.0.1:8765/wgs/aquarium/aquarium.html?numFish=30000" 16
  echo "$T aquarium fps: $(grep ' top ' $M/$T-aq.txt | tail -8 | awk '{s+=$3;n++} END{printf "%.1f", s/n}')"
done; done
