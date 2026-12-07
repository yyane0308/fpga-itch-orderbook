import random
import struct
from market_feed import TickGenerator, BODY_FMT

gen = TickGenerator(seed=1)
rng = random.Random(7)

stream     = bytearray()
expected   = []        # 每筆有效訊息：(seq, px9, size, side)
exp_errors = 0
exp_gaps   = 0


def add_good(n):
    for _ in range(n):
        frame = gen.next_trade()
        stream.extend(frame)
        f = struct.unpack(BODY_FMT, frame[1:-1])
        # f: seq, sending, msg_size, block, template, schema, ver, transact, px9, size, secid, rpt, side
        expected.append((f[0], f[8], f[9], f[12]))


# 1. 20 筆正常成交
add_good(20)
# 2. 一筆壞掉的封包（價格被改壞）→ 檢查碼錯誤；它也佔用了一個序號，所以下一筆會出現缺號
bad = bytearray(gen.next_trade())
bad[35] ^= 0xFF
stream.extend(bad)
exp_errors += 1
exp_gaps   += 1

# 3. 10 筆正常
add_good(10)

# 4. 15 個雜訊 bytes（不含 0xA5），解析器要能略過並重新同步
stream.extend(rng.choice([b for b in range(256) if b != 0xA5]) for _ in range(15))

# 5. 10 筆正常
add_good(10)

# 6. 模擬網路掉了 3 個封包：序號直接跳號
gen.seq += 3
exp_gaps += 1

# 7. 10 筆正常
add_good(10)

# ===== 寫出給 Verilog testbench 讀的檔案 =====
with open("stim.mem", "w") as f:
    for b in stream:
        f.write(f"{b:02x}\n")

words = [len(expected), len(stream), exp_errors, exp_gaps]
for seq, px9, size, side in expected:
    words += [seq, px9 & 0xFFFFFFFF, px9 >> 32, size, side]
with open("expect.mem", "w") as f:
    for w in words:
        f.write(f"{w:08x}\n")

print(f"stream: {len(stream)} bytes")
print(f"expected: {len(expected)} messages, {exp_errors} error, {exp_gaps} gaps")
