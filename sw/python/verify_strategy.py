import struct
import time
import serial
from market_feed import TickGenerator, decode_frame, PRICE_SCALE
from strategy_ref import run_strategy, BUY

PORT = "COM3"
N    = 1000

ORDER_SYNC = 0xC3
ORDER_FMT  = "<BIqH"                                # side, seq, px9, latency
ORDER_LEN  = 1 + struct.calcsize(ORDER_FMT) + 1     # 17


def xor_all(data: bytes) -> int:
    c = 0
    for b in data:
        c ^= b
    return c


def parse_orders(data: bytes):
    orders, i = [], 0
    while i + ORDER_LEN <= len(data):
        frame = data[i:i + ORDER_LEN]
        if frame[0] == ORDER_SYNC and xor_all(frame[1:]) == 0:
            orders.append(struct.unpack(ORDER_FMT, frame[1:-1]))
            i += ORDER_LEN
        else:
            i += 1
    return orders


# ===== 產生行情與預期下單 =====
gen    = TickGenerator(start_price=23000, seed=2026)
stream = bytearray()
ticks  = []
for _ in range(N):
    frame = gen.next_trade()
    stream.extend(frame)
    m = decode_frame(frame)
    ticks.append((m["seq"], m["price"] * PRICE_SCALE, m["size"]))
expected = run_strategy(ticks)

# ===== 送出行情、收回下單 =====
with serial.Serial(PORT, 115200, timeout=0.5) as ser:
    ser.set_buffer_size(rx_size=65536, tx_size=65536)
    ser.reset_input_buffer()
    t0 = time.perf_counter()
    ser.write(stream)
    data = bytearray()
    need = len(expected) * ORDER_LEN
    while len(data) < need and time.perf_counter() - t0 < 15:
        data += ser.read(4096)

orders   = parse_orders(bytes(data))
got      = [(side, seq, px) for side, seq, px, lat in orders]
lats     = sorted({lat for *_, lat in orders})
mismatch = sum(1 for a, b in zip(got, expected) if a != b)
buys     = sum(1 for o in expected if o[0] == BUY)

print(f"sent {N} ticks")
print(f"expected orders: {len(expected)} ({buys} buy, {len(expected) - buys} sell), received: {len(got)}")
print(f"mismatches: {mismatch}")
print(f"tick -> signal latency: {lats} clock cycles = {[l * 10 for l in lats]} ns")
for side, seq, px, lat in orders[:5]:
    print(f"  {'BUY ' if side == BUY else 'SELL'}  tick #{seq}  @ {px // PRICE_SCALE}  ({lat} cycles)")

print("PASS" if (got == expected) else "FAIL")
