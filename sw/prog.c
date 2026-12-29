// Freestanding RV32I test program. main() returns a signature that must equal
// the value computed by the same code on the host. No .rodata/.data allowed:
// the data port cannot reach instruction memory.
#include <stdint.h>
typedef uint32_t u32;
typedef struct { int8_t a; uint8_t b; int16_t c; uint16_t d; int32_t e; } rec;

static __attribute__((noinline)) u32 mul(u32 a, u32 b) {
    u32 r = 0; while (b) { if (b & 1) r += a; a <<= 1; b >>= 1; } return r; }
static __attribute__((noinline)) u32 divrem(u32 n, u32 d, u32 *rem) {
    u32 q = 0, r = 0;
    for (int i = 31; i >= 0; i--) { r = (r << 1) | ((n >> i) & 1); if (r >= d) { r -= d; q |= 1u << i; } }
    *rem = r; return q; }
static __attribute__((noinline)) u32 crc32(const volatile uint8_t *p, int n) {
    u32 c = ~0u;
    while (n--) { c ^= *p++; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & -(c & 1)); }
    return ~c; }
static __attribute__((noinline)) void qsort_(int32_t *v, int lo, int hi) {
    if (lo >= hi) return;
    int32_t p = v[(lo + hi) >> 1]; int i = lo, j = hi;
    while (i <= j) { while (v[i] < p) i++; while (v[j] > p) j--;
        if (i <= j) { int32_t t = v[i]; v[i] = v[j]; v[j] = t; i++; j--; } }
    qsort_(v, lo, j); qsort_(v, i, hi); }
static __attribute__((noinline)) u32 fib(u32 n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }

int main(void) {
    int32_t v[64]; volatile uint8_t b[64]; volatile rec r[8];
    u32 x = 0x12345678, sig = 0, rem;
    for (int i = 0; i < 64; i++) { x = mul(x, 1664525u) + 1013904223u; v[i] = (int32_t)x; b[i] = x >> 11; }
    qsort_(v, 0, 63);
    for (int i = 1; i < 64; i++) if (v[i - 1] > v[i]) return 0xBAD;
    for (int i = 0; i < 64; i++) sig = (sig << 5 | sig >> 27) ^ (u32)v[i];
    sig ^= crc32(b, 64);
    for (int i = 0; i < 8; i++) { r[i].a = v[i]; r[i].b = v[i] >> 3; r[i].c = v[i] >> 5; r[i].d = v[i] >> 7; r[i].e = v[i]; }
    for (int i = 0; i < 8; i++) sig = mul(sig, 31) + r[i].a + r[i].b + r[i].c + r[i].d + (r[i].e >> 9);
    sig ^= divrem(0xDEADBEEFu, 1237u, &rem); sig += rem;
    return sig + fib(12);
}
