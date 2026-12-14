#!/usr/bin/env bash
# Build ACPICA 20160930 acpiexec (the interpreter version macOS AppleACPIPlatform uses) in WSL.
set -e
mkdir -p ~/acpica && cd ~/acpica
[ -d acpica-20160930 ] || { curl -sSL -o a.tgz https://github.com/acpica/acpica/archive/refs/tags/R09_30_16.tar.gz; tar xzf a.tgz; mv acpica-R09_30_16 acpica-20160930; }
cd acpica-20160930
sed -i 's/^BOOLEAN *AcpiGbl_DbOpt_NoRegionSupport *= *FALSE;/extern BOOLEAN AcpiGbl_DbOpt_NoRegionSupport;/' source/tools/acpiexec/aemain.c
make -j8 acpiexec NOWERROR=TRUE CWARNINGFLAGS="-w -fcommon" >/tmp/b.log 2>&1 || { tail -5 /tmp/b.log | cut -c1-300; exit 1; }
generate/unix/bin/acpiexec -v | head -3
