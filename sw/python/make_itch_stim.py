from itch_feed import ItchSim, decode_frame
import random

N = 3000

sim = ItchSim(seed=7)
rng = random.Random(3)

stream   = bytearray()
expected = []          # 每則有效訊息：(type, ref, side, shares, price)
exp_err  = 0

for i in range(N):
    f = sim.next_frame()

    if i == 1000:                                   # 1 則壞掉的封包
        bad = bytearray(f)
        bad[10] ^= 0xFF
        stream.extend(bad)
        exp_err += 1
        continue
    if i == 2000:                                   # 15 個雜訊 bytes（不含 0xA5）
        stream.extend(rng.choice([b for b in range(256) if b != 0xA5]) for _ in range(15))

    stream.extend(f)
    m = decode_frame(f)
    expected.append((
        ord(m["type"]),
        m["ref"],
        ord(m["side"]) if m["type"] == "A" else 0,
        m.get("shares", 0),
        m.get("price", 0),
    ))

with open("itch_stim.mem", "w") as fp:
    for b in stream:
        fp.write(f"{b:02x}\n")

words = [len(expected), len(stream), exp_err]
for t, ref, side, sh, px in expected:
    words += [t, ref >> 32, ref & 0xFFFFFFFF, side, sh, px]
with open("itch_expect.mem", "w") as fp:
    for w in words:
        fp.write(f"{w:08x}\n")

print(f"stream: {len(stream)} bytes, {len(expected)} valid messages, {exp_err} corrupted")
