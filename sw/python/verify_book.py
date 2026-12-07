import struct
import time
import serial
from itch_feed import ItchSim, OrderBook, decode_frame

PORT = "COM3"
N    = 2000

REP_SYNC = 0x5B
REP_FMT  = ">IIIII"                    # seq, bid_px, bid_qty, ask_px, ask_qty（大端序）
REP_LEN  = 22


def xor_all(data: bytes) -> int:
    c = 0
    for b in data:
        c ^= b
    return c


def parse_reports(data: bytes):
    reps, i = [], 0
    while i + REP_LEN <= len(data):
        f = data[i:i + REP_LEN]
        if f[0] == REP_SYNC and xor_all(f[1:-1]) == f[-1]:
            reps.append(struct.unpack(REP_FMT, f[1:-1]))
            i += REP_LEN
        else:
            i += 1
    return reps
# ===== 產生行情，記下每則訊息之後的 BBO =====
sim      = ItchSim(seed=2026)
book     = OrderBook()
stream   = bytearray()
expected = []                          # expected[k] = 處理完第 k+1 則訊息後的 BBO
changes, last = 0, None

for _ in range(N):
    f = sim.next_frame()
    stream.extend(f)
    book.apply(decode_frame(f))
    b = book.bbo()
    expected.append(b)
    if b != last:
        changes += 1
        last = b

# ===== 送出行情，收回 BBO 變動 =====
with serial.Serial(PORT, 115200, timeout=0.2) as ser:
    ser.set_buffer_size(rx_size=262144, tx_size=262144)
    ser.reset_input_buffer()
    t0 = time.perf_counter()
    ser.write(stream)
    deadline = t0 + len(stream) / 11000 + 2          # 傳完所需時間再多等 2 秒
    data = bytearray()
    while time.perf_counter() < deadline:
        data += ser.read(4096)

reps = parse_reports(bytes(data))

# ===== 逐筆比對 =====
bad, prev_seq = 0, 0
for seq, bp, bq, ap, aq in reps:
    ok = (prev_seq < seq <= N) and expected[seq - 1] == (bp, bq, ap, aq)
    if not ok:
        bad += 1
        if bad <= 5:
            print(f"  MISMATCH seq {seq}: got {(bp, bq, ap, aq)}, expected {expected[seq - 1] if seq <= N else '-'}")
    prev_seq = seq

final_ok = bool(reps) and reps[-1][1:] == expected[-1]
print(f"sent {N} ITCH messages ({len(stream)} bytes)")
print(f"BBO changed {changes} times, received {len(reps)} reports ({changes - len(reps)} conflated)")
print(f"mismatches: {bad}, final BBO matches: {final_ok}")
if reps:
    s, bp, bq, ap, aq = reps[-1]
    print(f"final BBO (after msg {s}): {bq} @ ${bp / 10000:.2f}  /  {aq} @ ${ap / 10000:.2f}")
print("PASS" if (bad == 0 and final_ok) else "FAIL")
