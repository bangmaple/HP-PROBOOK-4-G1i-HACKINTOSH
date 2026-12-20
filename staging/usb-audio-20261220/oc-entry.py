# usage: python3 -I oc-entry.py <config.plist> enable|disable|status
# Flips Kernel/Add Enabled for VoodooHDA_BL.kext by editing only that dict's <true/>/<false/> (rest byte-identical).
import re, sys
p, mode = sys.argv[1], sys.argv[2]
b = open(p, 'rb').read()
m = re.search(rb'<key>Add</key>\s*<array>', b[b.index(b'<key>Kernel</key>'):])
start = b.index(b'<key>Kernel</key>') + m.end()
i = b.index(b'<string>VoodooHDA_BL.kext</string>', start)
d0 = b.rfind(b'<dict>', 0, i); d1 = b.index(b'</dict>', i)
d = b[d0:d1]
e = re.search(rb'(<key>Enabled</key>\s*)<(true|false)/>', d)
cur = e.group(2).decode()
if mode == 'status': print(cur); sys.exit(0)
new = 'true' if mode == 'enable' else 'false'
if cur != new:
    d = d[:e.start()] + e.group(1) + b'<' + new.encode() + b'/>' + d[e.end():]
    open(p, 'wb').write(b[:d0] + d + b[d1:])
print(new)
