import random
import struct
import zlib

MY_MAC = bytes.fromhex("020000000002")
PC_MAC = bytes.fromhex("001122334455")
OTHER  = bytes.fromhex("0a1122334455")
MY_IP  = bytes([192, 168, 1, 250])
PC_IP  = bytes([192, 168, 1, 50])

rng    = random.Random(8)
cycles = []                                  # 每個 50 MHz 時脈：(crs_dv, rxd)
good_payloads = []
exp = {"good": 0, "bad": 0, "total": 0}


def ip_checksum(h: bytes) -> int:
    s = sum(struct.unpack("!10H", h))
    s = (s & 0xFFFF) + (s >> 16)
    s = (s & 0xFFFF) + (s >> 16)
    return (~s) & 0xFFFF


def udp_frame(payload, dst_mac=MY_MAC, dst_ip=MY_IP, dport=5000):
    udp = struct.pack("!HHHH", 40000, dport, 8 + len(payload), 0) + payload
    hdr = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(udp), 0, 0x4000, 64, 17, 0, PC_IP, dst_ip)
    hdr = hdr[:10] + struct.pack("!H", ip_checksum(hdr)) + hdr[12:]
    frame = dst_mac + PC_MAC + b"\x08\x00" + hdr + udp
    return frame + bytes(max(0, 60 - len(frame)))           # 太短就補 0 到 60 bytes


def raw_frame(dst_mac, ethertype, n):
    frame = dst_mac + PC_MAC + ethertype + bytes(rng.randrange(256) for _ in range(n))
    return frame + bytes(max(0, 60 - len(frame)))


def send(frame, corrupt=False):
    fcs = zlib.crc32(frame).to_bytes(4, "little")
    if corrupt:                                               # 改壞最後一個 byte（payload 或補的 0）
        frame = frame[:-1] + bytes([frame[-1] ^ 0x01])
    data   = b"\x55" * 7 + b"\xd5" + frame + fcs
    dibits = [(b >> (2 * k)) & 3 for b in data for k in range(4)]
    toggle = rng.random() < 0.3
    n = len(dibits)
    for i, d in enumerate(dibits):
        cycles.append((i % 2 if toggle and i >= n - 8 else 1, d))
    cycles.extend([(0, 0)] * 48)
    exp["total"] += 1


cycles.extend([(0, 0)] * 20)
for _ in range(300):
    payload = bytes(rng.randrange(256) for _ in range(rng.choice([1, 5, 17, rng.randint(1, 400)])))
    r = rng.random()
    if r < 0.60:                                              # 正確的封包
        send(udp_frame(payload))
        exp["good"] += 1
        good_payloads.append(payload)
    elif r < 0.70:                                            # CRC 錯誤： payload 已輸出，要被丟棄
        send(udp_frame(payload), corrupt=True)
        exp["bad"] += 1
    elif r < 0.78:
        send(udp_frame(payload, dport=5001))                  # 別的 port
    elif r < 0.86:
        send(udp_frame(payload, dst_ip=bytes([192, 168, 1, 99])))   # 別的 IP
    elif r < 0.93:
        send(raw_frame(b"\xff" * 6, b"\x08\x06", 28))         # 廣播 ARP（不是 IPv4）
    else:
        send(udp_frame(payload, dst_mac=OTHER))               # 別的 MAC

crc = zlib.crc32(b"".join(good_payloads))

with open("udp_stim.mem", "w") as f:
    for crs, d in cycles:
        f.write(f"{(crs << 2) | d:x}\n")
with open("udp_expect.mem", "w") as f:
    for v in (exp["good"], exp["bad"], exp["total"], crc):
        f.write(f"{v:08x}\n")

print(f"{len(cycles)} cycles, {exp['total']} frames: good={exp['good']} bad= {exp['bad']}")
print(f"payload bytes: {sum(map(len, good_payloads))}, CRC32 = {crc:08X}")
