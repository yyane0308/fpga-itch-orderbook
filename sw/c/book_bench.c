// C 版 order book + BBO：跟 FPGA 用相同的資料結構，量每則訊息的處理延遲
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include <x86intrin.h>

#define BASE 950000u
#define TICK 100u
#define NLVL 1024

typedef struct { uint8_t side; uint16_t lvl; uint32_t shares; } Order;

static Order    ord[1024];               // 委託單表：order reference 低 10 位元當索引
static uint32_t qty[2][NLVL];            // 價位表：[0] 買、[1] 賣
static uint64_t bm[2][NLVL / 64];        // 點陣圖：每邊 16 個 64 位元
static uint32_t summ[2];                 // 摘要：哪幾個 64 位元不是 0

static inline uint32_t be32(const uint8_t *p) {
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static inline void set_level(int s, int lvl, uint32_t q) {
    int      w = lvl >> 6;
    uint64_t b = 1ULL << (lvl & 63);
    qty[s][lvl] = q;
    if (q) bm[s][w] |= b; else bm[s][w] &= ~b;
    if (bm[s][w]) summ[s] |= 1u << w; else summ[s] &= ~(1u << w);
}

static inline void apply(const uint8_t *m) {
    uint32_t slot = ((uint32_t)m[17] << 8 | m[18]) & 1023;   // ref 在 byte 11..18，取最低 10 位元
    Order   *o    = &ord[slot];
    switch (m[0]) {
    case 'A': {
        int      s   = (m[19] == 'S');
        uint32_t sh  = be32(m + 20);
        uint32_t px  = be32(m + 32);
        int      lvl = (int)((px - BASE) / TICK);
        o->side = (uint8_t)s; o->lvl = (uint16_t)lvl; o->shares = sh;
        set_level(s, lvl, qty[s][lvl] + sh);
        break;
    }
    case 'E': case 'X': {
        uint32_t sh = be32(m + 19);
        o->shares -= sh;
        set_level(o->side, o->lvl, qty[o->side][o->lvl] - sh);
        break;
    }
    case 'D':
        set_level(o->side, o->lvl, qty[o->side][o->lvl] - o->shares);
        o->shares = 0;
        break;
    }
}

typedef struct { int hb, bl; uint32_t bq; int ha, al; uint32_t aq; } BBO;

static inline void get_bbo(BBO *r) {
    if (summ[0]) {                       // 買方：最高的價位
        int w = 31 - __builtin_clz(summ[0]);
        int l = w * 64 + 63 - __builtin_clzll(bm[0][w]);
        r->hb = 1; r->bl = l; r->bq = qty[0][l];
    } else { r->hb = 0; r->bl = 0; r->bq = 0; }
    if (summ[1]) {                       // 賣方：最低的價位
        int w = __builtin_ctz(summ[1]);
        int l = w * 64 + __builtin_ctzll(bm[1][w]);
        r->ha = 1; r->al = l; r->aq = qty[1][l];
    } else { r->ha = 0; r->al = 0; r->aq = 0; }
}

// ---------- CRC32（與 zlib 相同） ----------
static uint32_t crc_tab[256];
static void crc_init(void) {
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++) c = (c & 1) ? (c >> 1) ^ 0xEDB88320u : c >> 1;
        crc_tab[i] = c;
    }
}
static uint32_t crc_update(uint32_t c, const uint8_t *p, size_t n) {
    while (n--) c = crc_tab[(c ^ *p++) & 0xFF] ^ (c >> 8);
    return c;
}

// ---------- 時間戳 ----------
static inline uint64_t tsc_start(void) { _mm_lfence(); uint64_t t = __rdtsc(); _mm_lfence(); return t; }
static inline uint64_t tsc_end(void)   { unsigned a; uint64_t t = __rdtscp(&a); _mm_lfence(); return t; }

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "itch_msgs.bin";
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); return 1; }
    fseek(f, 0, SEEK_END); long size = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *buf = malloc((size_t)size);
    if (fread(buf, 1, (size_t)size, f) != (size_t)size) { perror("read"); return 1; }
    fclose(f);

    // 建立訊息索引
    size_t n = 0;
    for (long p = 0; p + 2 <= size; p += 2 + (buf[p] << 8 | buf[p + 1])) n++;
    const uint8_t **msgs = malloc(n * sizeof *msgs);
    size_t k = 0;
    for (long p = 0; p + 2 <= size; p += 2 + (buf[p] << 8 | buf[p + 1])) msgs[k++] = buf + p + 2;

    // 校正 TSC 頻率
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    uint64_t c0 = __rdtsc();
    double ns;
    do {
        clock_gettime(CLOCK_MONOTONIC, &b);
        ns = (b.tv_sec - a.tv_sec) * 1e9 + (b.tv_nsec - a.tv_nsec);
    } while (ns < 2e8);
    double ghz = (double)(__rdtsc() - c0) / ns;

    // 量測本身的開銷（取最小值，之後扣掉）
    uint64_t ovh = UINT64_MAX;
    for (int i = 0; i < 100000; i++) {
        uint64_t t0 = tsc_start(), t1 = tsc_end();
        if (t1 - t0 < ovh) ovh = t1 - t0;
    }

    crc_init();
    uint32_t  crc = 0xFFFFFFFFu;
    uint64_t *lat = malloc(n * sizeof *lat);

    for (size_t i = 0; i < n; i++) {
        BBO r;
        uint64_t t0 = tsc_start();
        apply(msgs[i]);                  // ---- 量測範圍：更新 order book + 找 BBO ----
        get_bbo(&r);
        uint64_t t1 = tsc_end();
        uint64_t d  = t1 - t0;
        lat[i] = d > ovh ? d - ovh : 0;

        uint8_t rec[14] = {               // 跟 FPGA / Python 一樣的 14 bytes 格式
            (uint8_t)r.hb, (uint8_t)(r.bl >> 8), (uint8_t)r.bl,
            (uint8_t)(r.bq >> 24), (uint8_t)(r.bq >> 16), (uint8_t)(r.bq >> 8), (uint8_t)r.bq,
            (uint8_t)r.ha, (uint8_t)(r.al >> 8), (uint8_t)r.al,
            (uint8_t)(r.aq >> 24), (uint8_t)(r.aq >> 16), (uint8_t)(r.aq >> 8), (uint8_t)r.aq,
        };
        crc = crc_update(crc, rec, 14);
    }
    crc ^= 0xFFFFFFFFu;

    qsort(lat, n, sizeof *lat, cmp_u64);
    double tot = 0;
    for (size_t i = 0; i < n; i++) tot += lat[i];

    #define PCT(p) (lat[(size_t)((p) * (n - 1))] / ghz)
    printf("messages: %zu, TSC %.3f GHz, timer overhead %llu cycles (subtracted)\n",
           n, ghz, (unsigned long long)ovh);
    printf("BBO hash: %08X\n", crc);
    printf("latency (apply + BBO), ns:\n");
    printf("  min    %8.1f\n", lat[0] / ghz);
    printf("  p50    %8.1f\n", PCT(0.50));
    printf("  p90    %8.1f\n", PCT(0.90));
    printf("  p99    %8.1f\n", PCT(0.99));
    printf("  p99.9  %8.1f\n", PCT(0.999));
    printf("  p99.99 %8.1f\n", PCT(0.9999));
    printf("  max    %8.1f\n", lat[n - 1] / ghz);
    printf("  mean   %8.1f\n", tot / n / ghz);
    return 0;
}
