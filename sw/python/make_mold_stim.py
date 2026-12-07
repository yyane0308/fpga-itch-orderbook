import random
import struct
import zlib

from itch_feed import ItchSim, OrderBook, decode_frame, BASE, TICK

MY_MAC  = bytes.fromhex("020000000002")
PC_MAC  = bytes.fromhex("001122334455")
MY_IP   = bytes([192, 168, 1, 250])
PC_IP   = bytes([192, 168, 1, 50])
SESSION = b"FPGAHFT001"
N_MSGS  = 2000

rng    = random.Random(12)
cycles = []


def ip_checksum(h: bytes) -> int:
    s = sum(struct.unpack("!10H", h))
    s = (s & 0xFFFF) + (s >> 16)
    s = (s & 0xFFFF) + (s >> 16)
    return (~s) & 0xFFFF


def udp_frame(payload, dport=5000):
    udp = struct.pack("!HHHH", 40000, dport, 8 + len(payload), 0) + payload
    hdr = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(udp), 0, 0x4000, 64, 17, 0, PC_IP, MY_IP)
    hdr = hdr[:10] + struct.pack("!H", ip_checksum(hdr)) + hdr[12:]
    frame = MY_MAC + PC_MAC + b"\x08\x00" + hdr + udp
    return frame + bytes(max(0, 60 - len(frame)))
def send(frame):
    data = b"\x55" * 7 + b"\xd5" + frame + zlib.crc32(frame).to_bytes(4, "little")
    for b in data:
        for k in range(4):
            cycles.append((1, (b >> (2 * k)) & 3))
    cycles.extend([(0, 0)] * 48)


def bbo_record(book):
    bp, bq, ap, aq = book.bbo()
    return struct.pack(">BHIBHI",
                       1 if bp else 0, (bp - BASE) // TICK if bp else 0, bq,
                       1 if ap else 0, (ap - BASE) // TICK if ap else 0, aq)


sim, book = ItchSim(seed=12), OrderBook()
seq, sent = 1, 0
bbo_bytes = bytearray()
n_packets = 0

cycles.extend([(0, 0)] * 20)
while sent < N_MSGS:
    if rng.random() < 0.05:                                   # 心跳封包
        send(udp_frame(SESSION + struct.pack(">QH", seq, 0)))
        n_packets += 1
    if rng.random() < 0.05:                                   # 別的 port：應該被忽略
        send(udp_frame(SESSION + struct.pack(">QH", 999, 0), dport=5001))

    k = min(rng.randint(1, 8), N_MSGS - sent)
    blocks = bytearray()
    for _ in range(k):
        f = sim.next_frame()
        msg = f[3:-1]                                         # 去掉 UART 的 Sync、長度、檢查碼
        blocks += struct.pack(">H", len(msg)) + msg
        book.apply(decode_frame(f))
        bbo_bytes += bbo_record(book)
    send(udp_frame(SESSION + struct.pack(">QH", seq, k) + blocks))
    seq  += k
    sent += k
    n_packets += 1

bbo_hash = zlib.crc32(bytes(bbo_bytes))
with open("mold_stim.mem", "w") as f:
    for crs, d in cycles:
        f.write(f"{(crs << 2) | d:x}\n")
with open("mold_expect.mem", "w") as f:
    for v in (N_MSGS, 0, bbo_hash):                           # 訊息數、缺號數、BBO 雜湊
        f.write(f"{v:08x}\n")

print(f"{len(cycles)} cycles, {n_packets} MoldUDP64 packets, {N_MSGS} ITCH messages")
print(f"BBO hash = {bbo_hash:08X}")
