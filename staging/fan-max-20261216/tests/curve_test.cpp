// host-side unit test of fanParseCurve (extracted verbatim from SMCHPFan.inc by tests/curve_test.sh)
#include <cstdio>
#include <cstdint>
struct SMCHPFan { static constexpr int kCurveMax = 8; };
#include "curve_fn.inc"
int main() {
	struct { const char *s; int n; } c[] = {{"50:30,60:45,68:70,75:100", 4}, {"40:20", 1}, {"60:50,50:40", -1}, {"20:50", -1},
		{"50:130", -1}, {"50:30,", 1}, {"", -1}, {"50:30,60:40,61:41,62:42,63:43,64:44,65:45,66:46,67:47", -1}, {"55 : 40", 1}, {"55:40\n", 1}};
	int bad = 0;
	for (auto &x : c) { uint8_t t[8], p[8]; int n = fanParseCurve(x.s, t, p); printf("%-40s -> %d %s\n", x.s, n, n == x.n ? "ok" : "BAD"); bad += n != x.n; }
	printf("RESULT %s\n", bad ? "FAIL" : "PASS"); return bad;
}
