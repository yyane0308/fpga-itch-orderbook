from itch_feed import ItchSim, decode_frame, BASE, TICK

N = 100_000

sim  = ItchSim(seed=99)
last = None
dist = []            # 每次最佳價位被清空，線性搜尋要往下掃幾格

for _ in range(N):
    m = decode_frame(sim.next_frame())
    bp, _, ap, _ = sim.book.bbo()
    if last:
        lbp, lap = last
        if lbp and bp and bp < lbp:
            dist.append((lbp - bp) // TICK)
        if lap and ap and ap > lap:
            dist.append((ap - lap) // TICK)
    last = (bp, ap)

dist.sort()
n = len(dist)
print(f"{N} messages, best level cleared {n} times")
print(f"linear search cycles: mean {sum(dist) / n:.2f}, median {dist[n // 2]}, "
      f"p99 {dist[int(n * 0.99)]}, max {dist[-1]}")
print(f"worst case possible: 1023 cycles")
print(f"priority encoder: always 2 cycles")
