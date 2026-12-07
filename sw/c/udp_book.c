// 軟體版行情系統：UDP 收 MoldUDP64/ITCH → order book → BBO 變動以 UDP 回報
// 用 SO_TIMESTAMPING 量「核心收到封包 → 回報交給網卡」的延遲，與 FPGA 比較
// 用法：./udp_book      阻塞模式（程式睡覺，封包到了才被叫醒）
//       ./udp_book -p   忙輪詢模式（程式一直問有沒有封包）
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include <errno.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <linux/net_tstamp.h>
#include <linux/errqueue.h>

#define BASE 950000u
#define TICK 100u
#define NLVL 1024
#define MAXS 200000

// ==================== order book（與 book_bench.c 相同） ====================
typedef struct { uint8_t side; uint16_t lvl; uint32_t shares; } Order;
static Order    ord[1024];
static uint32_t qty[2][NLVL];
static uint64_t bm[2][NLVL / 64];
static uint32_t summ[2];

static inline uint16_t be16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }
static inline uint32_t be32(const uint8_t *p) {
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static inline void put32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; }

static void book_clear(void) {
    memset(ord, 0, sizeof ord); memset(qty, 0, sizeof qty);
    memset(bm, 0, sizeof bm);   memset(summ, 0, sizeof summ);
}

static inline void set_level(int s, int lvl, uint32_t q) {
    int w = lvl >> 6; uint64_t b = 1ULL << (lvl & 63);
    qty[s][lvl] = q;
    if (q) bm[s][w] |= b; else bm[s][w] &= ~b;
    if (bm[s][w]) summ[s] |= 1u << w; else summ[s] &= ~(1u << w);
}

static inline void apply(const uint8_t *m) {
    uint32_t slot = ((uint32_t)m[17] << 8 | m[18]) & 1023;
    Order *o = &ord[slot];
    switch (m[0]) {
    case 'A': {
        int s = (m[19] == 'S');
        uint32_t sh = be32(m + 20), px = be32(m + 32);
        int lvl = (int)((px - BASE) / TICK);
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
    if (summ[0]) {
        int w = 31 - __builtin_clz(summ[0]);
        int l = w * 64 + 63 - __builtin_clzll(bm[0][w]);
        r->hb = 1; r->bl = l; r->bq = qty[0][l];
    } else { r->hb = 0; r->bl = 0; r->bq = 0; }
    if (summ[1]) {
        int w = __builtin_ctz(summ[1]);
        int l = w * 64 + __builtin_ctzll(bm[1][w]);
        r->ha = 1; r->al = l; r->aq = qty[1][l];
    } else { r->ha = 0; r->al = 0; r->aq = 0; }
}

// ==================== 時間與統計 ====================
static int64_t ts_ns(const struct timespec *t) { return (int64_t)t->tv_sec * 1000000000LL + t->tv_nsec; }
static int64_t now_ns(void) { struct timespec t; clock_gettime(CLOCK_REALTIME, &t); return ts_ns(&t); }

static int64_t st_total[MAXS], st_rx[MAXS], st_proc[MAXS], st_tx[MAXS];
static size_t  nst = 0;

static int cmp_i64(const void *a, const void *b) {
    int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
    return (x > y) - (x < y);
}

static double pct(int64_t *v, size_t n, double p) { return v[(size_t)(p * (n - 1))] / 1000.0; }

static void report(const char *mode) {
    if (nst == 0) return;
    qsort(st_total, nst, sizeof(int64_t), cmp_i64);
    qsort(st_rx,    nst, sizeof(int64_t), cmp_i64);
    qsort(st_proc,  nst, sizeof(int64_t), cmp_i64);
    qsort(st_tx,    nst, sizeof(int64_t), cmp_i64);
    printf("\n[%s] %zu reports, latency in microseconds\n", mode, nst);
    printf("                       min      p50      p90      p99    p99.9      max\n");
    printf("  kernel RX -> NIC TX %7.2f  %7.2f  %7.2f  %7.2f  %7.2f  %7.2f\n",
           st_total[0] / 1000.0, pct(st_total, nst, .5), pct(st_total, nst, .9),
           pct(st_total, nst, .99), pct(st_total, nst, .999), st_total[nst - 1] / 1000.0);
    printf("    RX: kernel -> app %7.2f  %7.2f  %7.2f  %7.2f  %7.2f  %7.2f\n",
           st_rx[0] / 1000.0, pct(st_rx, nst, .5), pct(st_rx, nst, .9),
           pct(st_rx, nst, .99), pct(st_rx, nst, .999), st_rx[nst - 1] / 1000.0);
    printf("    app processing    %7.2f  %7.2f  %7.2f  %7.2f  %7.2f  %7.2f\n",
           st_proc[0] / 1000.0, pct(st_proc, nst, .5), pct(st_proc, nst, .9),
           pct(st_proc, nst, .99), pct(st_proc, nst, .999), st_proc[nst - 1] / 1000.0);
    printf("    TX: app -> NIC    %7.2f  %7.2f  %7.2f  %7.2f  %7.2f  %7.2f\n",
           st_tx[0] / 1000.0, pct(st_tx, nst, .5), pct(st_tx, nst, .9),
           pct(st_tx, nst, .99), pct(st_tx, nst, .999), st_tx[nst - 1] / 1000.0);
    fflush(stdout);
    nst = 0;
}

static int64_t get_ts(struct msghdr *mh) {
    for (struct cmsghdr *c = CMSG_FIRSTHDR(mh); c; c = CMSG_NXTHDR(mh, c))
        if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_TIMESTAMPING) {
            struct scm_timestamping *s = (struct scm_timestamping *)CMSG_DATA(c);
            return ts_ns(&s->ts[0]);                       // ts[0] = 軟體時間戳
        }
    return 0;
}

// ==================== 主程式 ====================
int main(int argc, char **argv) {
    int busy = (argc > 1 && strcmp(argv[1], "-p") == 0);
    const char *mode = busy ? "busy polling" : "blocking";

    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in addr = { .sin_family = AF_INET, .sin_port = htons(5000), .sin_addr.s_addr = INADDR_ANY };
    if (bind(fd, (struct sockaddr *)&addr, sizeof addr) < 0) { perror("bind"); return 1; }

    int tsflags = SOF_TIMESTAMPING_RX_SOFTWARE | SOF_TIMESTAMPING_TX_SOFTWARE |
                  SOF_TIMESTAMPING_SOFTWARE    | SOF_TIMESTAMPING_OPT_TSONLY;
    if (setsockopt(fd, SOL_SOCKET, SO_TIMESTAMPING, &tsflags, sizeof tsflags) < 0) { perror("SO_TIMESTAMPING"); return 1; }

    if (!busy) {
        struct timeval tv = { .tv_sec = 2, .tv_usec = 0 };
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    }

    printf("udp_book listening on UDP 5000 (%s mode), replies to sender port 6000\n", mode);
    fflush(stdout);

    book_clear();
    BBO last = {0};
    uint32_t seq = 0;
    int64_t last_pkt = 0;

    for (;;) {
        uint8_t pkt[2048], ctrl[512];
        struct sockaddr_in src;
        struct iovec  iov = { pkt, sizeof pkt };
        struct msghdr mh  = { .msg_name = &src, .msg_namelen = sizeof src,
                              .msg_iov = &iov, .msg_iovlen = 1,
                              .msg_control = ctrl, .msg_controllen = sizeof ctrl };

        ssize_t len = recvmsg(fd, &mh, busy ? MSG_DONTWAIT : 0);
        if (len < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) {          // 沒有封包：閒置 2 秒就印出統計
                if (nst && now_ns() - last_pkt > 2000000000LL) report(mode);
                continue;
            }
            perror("recvmsg"); return 1;
        }
        int64_t t_app = now_ns();                                     // ② 程式拿到資料
        int64_t t_rx  = get_ts(&mh);                                  // ① 核心收到封包
        last_pkt = t_app;
        if (len < 20) continue;

        // ---------- MoldUDP64：標頭 20 bytes，之後是 {長度 2 B, 訊息} × Count ----------
        uint16_t count = be16(pkt + 18);
        const uint8_t *p = pkt + 20, *end = pkt + len;
        int changed = 0;
        BBO r = last;

        for (uint16_t i = 0; i < count && p + 2 <= end; i++) {
            uint16_t ml = be16(p);
            const uint8_t *m = p + 2;
            if (m + ml > end) break;
            if (m[0] == 'S' && ml >= 12 && m[11] == 'O') {          // 新交易日
                book_clear(); seq = 0; memset(&last, 0, sizeof last); r = last; nst = 0;
            } else {
                apply(m);
                seq++;
                get_bbo(&r);
                if (memcmp(&r, &last, sizeof r) != 0) changed = 1;
            }
            p += 2 + ml;
        }
        if (!changed) continue;
        last = r;

        // ---------- 回報：0x5B + seq + 買價 + 買量 + 賣價 + 賣量 + XOR ----------
        uint8_t rep[22];
        rep[0] = 0x5B;
        put32(rep + 1,  seq);
        put32(rep + 5,  r.hb ? BASE + (uint32_t)r.bl * TICK : 0);
        put32(rep + 9,  r.bq);
        put32(rep + 13, r.ha ? BASE + (uint32_t)r.al * TICK : 0);
        put32(rep + 17, r.aq);
        uint8_t chk = 0;
        for (int i = 1; i <= 20; i++) chk ^= rep[i];
        rep[21] = chk;

        src.sin_port = htons(6000);
        int64_t t_send = now_ns();                                    // ③ 呼叫 sendto
        sendto(fd, rep, sizeof rep, 0, (struct sockaddr *)&src, sizeof src);

        // ---------- ④ 從 error queue 取回 TX 時間戳 ----------
        int64_t t_tx = 0;
        for (int tries = 0; tries < 200000 && !t_tx; tries++) {
            uint8_t dummy[64], ectrl[512];
            struct iovec  eiov = { dummy, sizeof dummy };
            struct msghdr eh   = { .msg_iov = &eiov, .msg_iovlen = 1,
                                   .msg_control = ectrl, .msg_controllen = sizeof ectrl };
            if (recvmsg(fd, &eh, MSG_ERRQUEUE | MSG_DONTWAIT) >= 0) t_tx = get_ts(&eh);
        }

        if (t_rx && t_tx && nst < MAXS) {
            st_total[nst] = t_tx  - t_rx;
            st_rx[nst]    = t_app - t_rx;
            st_proc[nst]  = t_send - t_app;
            st_tx[nst]    = t_tx  - t_send;
            nst++;
        }
    }
}
