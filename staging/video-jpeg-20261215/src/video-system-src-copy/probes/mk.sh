#!/bin/bash
# mk.sh name codec [key]
B=${PLUGDIR:-plug}/$1.bundle; rm -rf $B; mkdir -p $B/Contents/MacOS
clang -bundle -o $B/Contents/MacOS/$1 dummyplug.c -framework CoreFoundation
DEP=""; [ -n "${3:-}" ] && DEP="<key>CMDependencies</key><dict><key>IORegistryRequiredKey</key><string>$3</string></dict>"
cat > $B/Contents/Info.plist <<EOP
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$1</string><key>CFBundleIdentifier</key><string>probe.$1</string>
<key>CFBundlePackageType</key><string>BNDL</string><key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CMClassImplementations</key><array><dict>
 <key>CMClassID</key><string>com.apple.videotoolbox.videodecoder</string>
 <key>CMClassImplementationID</key><string>probe.$1</string>
 <key>CMClassImplementationName</key><string>probe $1</string>
 <key>CMClassImplementationVersion</key><integer>1</integer>
 <key>CMFactoryFunction</key><string>ProbeDummy_CreateInstance</string>
 <key>CMExecutableArchitectures</key><array><string>x86_64</string></array>
 $DEP
 <key>CMMatchingInfo</key><dict><key>VTCodecType</key><string>$2</string><key>VTIsHardwareAccelerated</key><true/><key>VTRating</key><integer>1000</integer></dict>
</dict></array></dict></plist>
EOP
