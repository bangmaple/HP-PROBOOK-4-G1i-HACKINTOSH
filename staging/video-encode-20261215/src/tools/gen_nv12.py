# gen_nv12.py W H N out: deterministic NV12 test frames (moving ramps, a moving box, a checker), integer arithmetic only
import sys
W, H, N, out = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
with open(out, 'wb') as f:
    for t in range(N):
        y = bytearray(W * H)
        bx, by = (t * 7) % max(1, W - 64), (t * 3) % max(1, H - 64)
        for r in range(H):
            row = r * W
            for c in range(W):
                v = ((c + 2 * t) * 255 // W + (r * 128 // H)) & 0xff
                if bx <= c < bx + 64 and by <= r < by + 64:
                    v = 235 if ((c // 8 + r // 8) & 1) else 16
                y[row + c] = v
        uv = bytearray(W * H // 2)
        for r in range(H // 2):
            for c in range(W // 2):
                uv[r * W + 2 * c] = (64 + (c * 128 // (W // 2)) + t) & 0xff
                uv[r * W + 2 * c + 1] = (192 - (r * 128 // (H // 2))) & 0xff
        f.write(y); f.write(uv)
