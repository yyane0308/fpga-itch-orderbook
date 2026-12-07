import random
import socket
import struct
import sys
import threading
import time
import zlib

from itch_feed import ItchSim, OrderBook, decode_frame, BASE, TICK

TARGET   = sys.argv[1] if len(sys.argv) > 1 else "192.168.1.250"   # 預設 FPGA；給 IP 就送到那台
FPGA     = (TARGET, 5000)
LISTEN   = ("0.0.0.0", 6000)
N_MSGS   = 20_000
PKT_RATE = 2000
SEED     = int(time.time())

SESSION  = f"FPGA{SEED % 1_000_000:06d}".encode()
REP_FMT  = ">IIIII"


def xor_all(data: bytes) -> int:
    c = 0
    for b in data:
        c ^= b
    return c


# ===== 接收執行緒 =====
reports, stop = [], threading.Event()
rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
rx.bind(LISTEN)
rx.settimeout(0.2)


def receiver():
    while not stop.is_set():
        try:
            data, _ = rx.recvfrom(2048)
        except socket.timeout:
            continue
        if len(data) == 22 and data[0] == 0x5B and xor_all(data[1:21]) == data[21]:
            reports.append(struct.unpack(REP_FMT, data[1:21]))


th = threading.Thread(target=receiver, daemon=True)
th.start()
tx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

# ===== 新交易日：System Event "O" =====
sys_event = b"S" + struct.pack(">HH", 0, 0) + (0).to_bytes(6, "big") + b"O"
tx.sendto(SESSION + struct.pack(">QH", 1, 1) + struct.pack(">H", len(sys_event)) + sys_event, FPGA)
time.sleep(0.01)

# ===== 送出行情 =====
rng = random.Random(SEED)
sim, book = ItchSim(seed=SEED), OrderBook()
expected, bbo_bytes = [], bytearray()
seq, sent, packets = 2, 0, 0
interval = 1.0 / PKT_RATE
t0 = next_t = time.perf_counter()

while sent < N_MSGS:
    k = min(rng.randint(1, 8), N_MSGS - sent)
    blocks = bytearray()
    for _ in range(k):
        f = sim.next_frame()
        msg = f[3:-1]
        blocks += struct.pack(">H", len(msg)) + msg
        book.apply(decode_frame(f))
        bp, bq, ap, aq = book.bbo()
        expected.append((bp, bq, ap, aq))
        bbo_bytes += struct.pack(">BHIBHI",
                                 1 if bp else 0, (bp - BASE) // TICK if bp else 0, bq,
                                 1 if ap else 0, (ap - BASE) // TICK if ap else 0, aq)

    while time.perf_counter() < next_t:
        pass
    tx.sendto(SESSION + struct.pack(">QH", seq, k) + blocks, FPGA)
    next_t += interval
    seq, sent, packets = seq + k, sent + k, packets + 1

elapsed = time.perf_counter() - t0
time.sleep(1.0)
stop.set()
th.join()

# ===== 逐筆比對 =====
changes = sum(1 for i in range(len(expected)) if i == 0 or expected[i] != expected[i - 1])
bad, prev = 0, 0
for s, bp, bq, ap, aq in reports:
    if not (prev < s <= N_MSGS) or expected[s - 1] != (bp, bq, ap, aq):
        bad += 1
        if bad <= 5:
            print(f"  MISMATCH seq {s}: got {(bp, bq, ap, aq)}")
    prev = s

final_ok = bool(reports) and reports[-1][1:] == expected[-1]

print(f"target {TARGET}, session {SESSION.decode()}, seed {SEED}")
print(f"sent {N_MSGS} ITCH messages in {packets} packets ({elapsed:.2f} s, {N_MSGS / elapsed:,.0f} msg/s)")
print(f"BBO changed {changes} times, received {len(reports)} UDP reports ({changes - len(reports)} conflated)")
print(f"mismatches: {bad}, final BBO matches: {final_ok}")
print(f"7-segment should show: {zlib.crc32(bytes(bbo_bytes)):08X}")
print("PASS" if (bad == 0 and final_ok) else "FAIL")
