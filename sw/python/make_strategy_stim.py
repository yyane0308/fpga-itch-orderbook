from market_feed import TickGenerator, decode_frame, PRICE_SCALE
from strategy_ref import run_strategy, BUY

N_TICKS = 1000

gen   = TickGenerator(start_price=23000, seed=11)
ticks = []
for _ in range(N_TICKS):
    m = decode_frame(gen.next_trade())
    ticks.append((m["seq"], m["price"] * PRICE_SCALE, m["size"]))

orders = run_strategy(ticks)


def write_mem(name, values, digits):
    with open(name, "w") as f:
        for v in values:
            f.write(f"{v:0{digits}x}\n")


write_mem("strat_px.mem",   [t[1] for t in ticks], 12)
write_mem("strat_size.mem", [t[2] for t in ticks],  4)
write_mem("strat_seq.mem",  [t[0] for t in ticks],  8)

words = [len(orders)]
for side, seq, px in orders:
    words += [side, seq, px & 0xFFFFFFFF, px >> 32]
write_mem("strat_orders.mem", words, 8)

buys = sum(1 for o in orders if o[0] == BUY)
print(f"{N_TICKS} ticks -> {len(orders)} orders ({buys} buy, {len(orders) - buys} sell)")
for side, seq, px in orders[:5]:
    print(f"  {'BUY ' if side == BUY else 'SELL'}  tick #{seq}  @ {px // PRICE_SCALE}")
