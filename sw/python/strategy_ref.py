K_FAST = 2          # 快線 EMA：α = 1/4
K_SLOW = 4          # 慢線 EMA：α = 1/16
WARMUP = 16         # 前 16 筆只暖機、不下單

BUY, SELL = 1, 2


def run_strategy(ticks):
    """ticks: [(seq, px9, size), ...]；回傳 [(side, seq, px9), ...]，跟硬體逐位元一致。"""
    ema_f = ema_s = None
    pv_sum = v_sum = 0
    prev_up = False
    orders = []

    for n, (seq, p, s) in enumerate(ticks):
        # EMA（第一筆當初始值，之後 ema += (p - ema) >> k）
        ema_f = p if ema_f is None else ema_f + ((p - ema_f) >> K_FAST)
        ema_s = p if ema_s is None else ema_s + ((p - ema_s) >> K_SLOW)
        # VWAP 比較（交叉相乘，不做除法）
        pv_sum += p * s
        v_sum  += s
        above = p * v_sum > pv_sum

        # 交叉偵測 + VWAP 濾網
        up = ema_f > ema_s
        if n >= WARMUP:
            if up and not prev_up and above:
                orders.append((BUY, seq, p))
            elif not up and prev_up and not above:
                orders.append((SELL, seq, p))
        prev_up = up

    return orders
