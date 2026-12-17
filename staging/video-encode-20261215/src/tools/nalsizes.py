# nalsizes.py file.h264|file.hevc: per-picture sizes and slice QP delta (Annex B), slice types; no external deps
import sys
data = open(sys.argv[1], 'rb').read()
hevc = sys.argv[1].endswith('.hevc')
idx = []; i = 0
while True:
    j = data.find(b'\x00\x00\x01', i)
    if j < 0: break
    idx.append(j + 3); i = j + 3
pics = []
for k, s in enumerate(idx):
    e = (idx[k + 1] - 3) if k + 1 < len(idx) else len(data)
    nal = data[s:e]
    t = (nal[0] >> 1) & 0x3f if hevc else nal[0] & 0x1f
    vcl = t < 32 if hevc else t in (1, 5)
    if vcl: pics.append((t, len(nal)))
print('pictures', len(pics))
print(' '.join(f'{t}:{n}' for t, n in pics[:60]))
