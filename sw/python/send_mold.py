import random
import socket
import struct
import time
import zlib

from itch_feed import ItchSim, OrderBook, decode_frame, BASE, TICK

FPGA    = ("192.168.1.250", 5000)
SESSION = b"FPGAHFT001"
N_MSGS  = 20_000

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
rng  = random.Random(2026)
sim, book = ItchSim(seed=2026), OrderBook()

seq, sent, packets = 1, 0, 0
bbo_bytes = bytearray()
t0 = time.perf_counter()
while sent < N_MSGS:
    k = min(rng.randint(1, 8), N_MSGS - sent)
    blocks = bytearray()
    for _ in range(k):
        f = sim.next_frame()
        msg = f[3:-1]
        blocks += struct.pack(">H", len(msg)) + msg
        book.apply(decode_frame(f))
        bp, bq, ap, aq = book.bbo()
        bbo_bytes += struct.pack(">BHIBHI",
                                 1 if bp else 0, (bp - BASE) // TICK if bp else 0, bq,
                                 1 if ap else 0, (ap - BASE) // TICK if ap else 0, aq)

    sock.sendto(SESSION + struct.pack(">QH", seq, k) + blocks, FPGA)
    seq     += k
    sent    += k
    packets += 1
    time.sleep(0.001)                  # 稍微控制速度，避免交換器緩衝區溢位

elapsed = time.perf_counter() - t0
bbo_hash = zlib.crc32(bytes(bbo_bytes))

print(f"sent {N_MSGS} ITCH messages in {packets} MoldUDP64 packets ({elapsed:.1f} s)")
print(f"7-segment should show: {bbo_hash:08X}")
print(f"LED15-8 should show {N_MSGS % 256} = {N_MSGS % 256:08b}, LED7-0 all off")
