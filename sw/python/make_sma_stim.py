from market_feed import TickGenerator, decode_frame, PRICE_SCALE

N_TICKS = 500
FAST    = 3          # SMA 快線：2^3 = 8 期
SLOW    = 5          # SMA 慢線：2^5 = 32 期
K_FAST  = 2          # EMA 快線：α = 1/4
K_SLOW  = 4          # EMA 慢線：α = 1/16

gen    = TickGenerator(start_price=23000, seed=5)
msgs   = [decode_frame(gen.next_trade()) for _ in range(N_TICKS)]
prices = [m["price"] * PRICE_SCALE for m in msgs]
sizes  = [m["size"] for m in msgs]


def sma_ref(prices, log2n):
    n      = 1 << log2n
    window = [0] * n
    total  = 0
    out    = []
    for i, p in enumerate(prices):
        total += p - window[i % n]
        window[i % n] = p
        out.append(total >> log2n)
    return out


def ema_ref(prices, k):
    ema = None
    out = []
    for p in prices:
        ema = p if ema is None else ema + ((p - ema) >> k)
        out.append(ema)
    return out


def vwap_ref(prices, sizes):
    """跟硬體相同：不做除法，用交叉相乘比較價格與 VWAP。"""
    pv_sum = 0
    v_sum  = 0
    above, pvs, vs = [], [], []
    for p, s in zip(prices, sizes):
        pv_sum += p * s
        v_sum  += s
        above.append(1 if p * v_sum > pv_sum else 0)
        pvs.append(pv_sum)
        vs.append(v_sum)
    return above, pvs, vs


def write_mem(name, values, digits):
    with open(name, "w") as f:
        for v in values:
            f.write(f"{v:0{digits}x}\n")


above, pvs, vs = vwap_ref(prices, sizes)

write_mem("sma_stim.mem",   prices,                   12)   # 48 位元
write_mem("sma_fast.mem",   sma_ref(prices, FAST),    12)
write_mem("sma_slow.mem",   sma_ref(prices, SLOW),    12)
write_mem("ema_fast.mem",   ema_ref(prices, K_FAST),  12)
write_mem("ema_slow.mem",   ema_ref(prices, K_SLOW),  12)
write_mem("vwap_size.mem",  sizes,                     4)   # 16 位元
write_mem("vwap_above.mem", above,                     1)
write_mem("vwap_pv.mem",    pvs,                      20)   # 80 位元
write_mem("vwap_v.mem",     vs,                        8)   # 32 位元

print(f"{N_TICKS} ticks, total volume = {vs[-1]} 口")
print(f"final VWAP = {pvs[-1] / vs[-1] / PRICE_SCALE:.4f}, last price = {prices[-1] // PRICE_SCALE}")
print(f"ticks above VWAP: {sum(above)} / {N_TICKS}")
