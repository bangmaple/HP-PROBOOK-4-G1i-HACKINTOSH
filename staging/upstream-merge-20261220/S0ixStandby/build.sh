#!/bin/bash
# Rebuild S0ixStandby 0.10.61 (upstream 0.10.11 3c0864c + HP 10d delta) from scratch and check the sha.
#   bash build.sh <empty-workdir> [upstream-git-url-or-path] [MacKernelSDK-git-path]
# Needs Xcode/CLT clang. Runs at background priority. Never installs anything.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
W=${1:?usage: build.sh <empty-workdir> [upstream] [sdk]}
UP=${2:-https://github.com/labrouss/S0ixStandby}
SDK=${3:-$HOME/hackintosh/src/upmerge-20261220/MacKernelSDK}   # acidanthera/MacKernelSDK @ 3f75008
WANT=290282517618acccc35b4345b6e748ae9035589124d58d4d1d276613a68563c8
mkdir -p "$W"; [ -z "$(ls -A "$W")" ] || { echo "workdir not empty: $W"; exit 1; }
git clone -q "$UP" "$W/S0ixStandby"
git clone -q "$SDK" "$W/MacKernelSDK"
(cd "$W/MacKernelSDK" && git checkout -q 3f75008)
cd "$W/S0ixStandby"
git checkout -q 3c0864c
git apply "$HERE/hp-merged-vs-upstream-0.10.11.patch"
ln -s ../MacKernelSDK MacKernelSDK
taskpolicy -b nice -n 20 make >build.log 2>&1 || { tail -20 build.log; exit 1; }
GOT=$(shasum -a 256 build/Release/S0ixStandby.kext/Contents/MacOS/S0ixStandby | cut -c1-64)
echo "built $GOT"
[ "$GOT" = "$WANT" ] && echo "MATCH staged kext" || { echo "MISMATCH (want $WANT)"; exit 1; }
