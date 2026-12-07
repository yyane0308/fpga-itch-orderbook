import random
import zlib

MY_MAC    = bytes.fromhex("020000000002")      # FPGA 的 MAC 位址
SRC_MAC   = bytes.fromhex("0a0000000001")
BROADCAST = b"\xff" * 6
OTHER_MAC = bytes.fromhex("0a1122334455")

rng    = random.Random(4)
cycles = []                                     # 每個 50 MHz 時脈：(crs_dv, rxd)
exp    = {"total": 0, "ok": 0, "bad": 0, "mine": 0}


def idle(n):
    cycles.extend([(0, 0)] * n)


def add_frame(dst, payload_len, corrupt=False, toggle=False, lead_zero=0):
    body = dst + SRC_MAC + b"\x08\x00" + bytes(rng.randrange(256) for _ in range(payload_len))
    fcs  = zlib.crc32(body).to_bytes(4, "little")         # 乙太網路 FCS
    if corrupt:                                             # 傳輸中某個位元出錯
        b = bytearray(body)
        b[20] ^= 0x01
        body = bytes(b)

    data   = b"\x55" * 7 + b"\xd5" + body + fcs
    dibits = [(byte >> (2 * k)) & 3 for byte in data for k in range(4)]   # LSB 先送

    cycles.extend([(1, 0)] * lead_zero)                     # 有些 PHY 開頭會先送幾個 00
    n = len(dibits)
    for i, d in enumerate(dibits):
        crs = 1
        if toggle and i >= n - 8:                           # 最後 2 個 byte： CRS_DV 交替
            crs = i % 2
        cycles.append((crs, d))

    exp["total"] += 1
    if corrupt:
        exp["bad"] += 1
    else:
        exp["ok"] += 1
        if dst == MY_MAC:
            exp["mine"] += 1


idle(20)
for _ in range(200):
    dst = rng.choice([MY_MAC, MY_MAC, BROADCAST, OTHER_MAC])
    add_frame(
        dst,
        payload_len=rng.randint(46, 300),
        corrupt=rng.random() < 0.1,
        toggle=rng.random() < 0.3,
        lead_zero=rng.randint(0, 4),
    )
    idle(48)                                                # 幀間距 12 bytes = 48 個時脈

with open("eth_stim.mem", "w") as f:
    for crs, d in cycles:
        f.write(f"{(crs << 2) | d:x}\n")

with open("eth_expect.mem", "w") as f:
    for k in ("total", "ok", "bad", "mine"):
        f.write(f"{exp[k]:08x}\n")

print(f"{len(cycles)} cycles, frames: total={exp['total']} ok={exp['ok']} bad={exp['bad']} to-my-MAC={exp['mine']}")
