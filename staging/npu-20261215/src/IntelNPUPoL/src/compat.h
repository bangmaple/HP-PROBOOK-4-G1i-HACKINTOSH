/* SPDX-License-Identifier: GPL-2.0-only */
/* Minimal Linux-type shim so the upstream ivpu register/API headers compile in a kext. */
#ifndef NPUPOL_COMPAT_H
#define NPUPOL_COMPAT_H

#include <stdint.h>

typedef uint8_t  u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int32_t  s32;
typedef int64_t  s64;

#ifndef BIT
#define BIT(n)            (1UL << (n))
#endif
#define BIT_ULL(n)        (1ULL << (n))
#define BIT_MASK(n)       (1UL << ((n) % 64))
#define GENMASK(h, l)     (((~0UL) - (1UL << (l)) + 1) & (~0UL >> (63 - (h))))
#define GENMASK_ULL(h, l) (((~0ULL) - (1ULL << (l)) + 1) & (~0ULL >> (63 - (h))))

/* FIELD_PREP / FIELD_GET without the compile-time checks. */
static inline unsigned long long npu_ffs64(unsigned long long m) { return m ? (unsigned long long)__builtin_ctzll(m) : 0; }
#define FIELD_PREP(mask, val) ((((unsigned long long)(val)) << npu_ffs64(mask)) & (mask))
#define FIELD_GET(mask, reg)  ((((unsigned long long)(reg)) & (mask)) >> npu_ffs64(mask))

#define SZ_4K   0x1000ULL
#define SZ_16K  0x4000ULL
#define SZ_64K  0x10000ULL
#define SZ_512K 0x80000ULL
#define SZ_1M   0x100000ULL
#define SZ_64M  0x4000000ULL
#define SZ_256M 0x10000000ULL
#define SZ_2G   0x80000000ULL
#define SZ_128G 0x2000000000ULL

#endif
