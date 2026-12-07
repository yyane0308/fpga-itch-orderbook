from itch_feed import ItchSim, OrderBook, decode_frame, BASE, TICK, N_LEVELS

N = 5000

sim    = ItchSim(seed=21)
book   = OrderBook()
stream = bytearray()
events = []                 # 每則訊息：(side, level, 該價位新總量)
bbos   = []                 # 每則訊息之後的 BBO


def to_lvl(px):
    return (px - BASE) // TICK


for _ in range(N):
    f = sim.next_frame()
    stream.extend(f)
    m = decode_frame(f)

    # 先查出這則訊息影響哪一邊、哪個價位（E/X/D 要在 apply 之前查）
    if m["type"] == "A":
        side, px = m["side"], m["price"]
    else:
        side, px, _ = book.orders[m["ref"]]

    book.apply(m)
    events.append((0 if side == "B" else 1, to_lvl(px), book.levels[side].get(px, 0)))

    bp, bq, ap, aq = book.bbo()
    bbos.append((
        (1 << 16 | to_lvl(bp)) if bp else 0, bq,      # {有買價, 價位}，總量
        (1 << 16 | to_lvl(ap)) if ap else 0, aq,      # {有賣價, 價位}，總量
    ))


def write_mem(name, values, digits):
    with open(name, "w") as fp:
        for v in values:
            fp.write(f"{v:0{digits}x}\n")


write_mem("book_stim.mem", stream, 2)

words = [len(events), len(stream)]
for side, lvl, qty in events:
    words += [side, lvl, qty]
write_mem("book_expect.mem", words, 8)

write_mem("book_bbo.mem", [w for b in bbos for w in b], 8)
# 最終整本 book：每個價位的總量
write_mem("book_final_bid.mem", [book.levels["B"].get(BASE + i * TICK, 0) for i in range(N_LEVELS)], 8)
write_mem("book_final_ask.mem", [book.levels["S"].get(BASE + i * TICK, 0) for i in range(N_LEVELS)], 8)

bp, bq, ap, aq = book.bbo()
print(f"{N} messages, {len(stream)} bytes")
print(f"final: {len(book.orders)} live orders, {len(book.levels['B'])} bid levels, {len(book.levels['S'])} ask levels")
print(f"final BBO: {bq} @ ${bp / 10000:.2f} (level {to_lvl(bp)})  /  {aq} @ ${ap / 10000:.2f} (level {to_lvl(ap)})")
