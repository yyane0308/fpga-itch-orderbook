import random
import socket
import time
import zlib

FPGA = "192.168.1.250"
N    = 200

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
rng  = random.Random(7)

payloads = []                      # 只有送到 port 5000 的才算
for i in range(N):
    p = bytes(rng.randrange(256) for _ in range(rng.randint(1, 1400)))
    if i % 10 == 9:
        sock.sendto(p, (FPGA, 5001))          # 別的 port：FPGA 應該忽略
    else:
        sock.sendto(p, (FPGA, 5000))
        payloads.append(p)
    time.sleep(0.005)

crc = zlib.crc32(b"".join(payloads))
print(f"sent {N} packets: {len(payloads)} to port 5000, {N - len(payloads)} to port 5001 (ignored)")
print(f"payload bytes: {sum(map(len, payloads))}")
print(f"7-segment should show: {crc:08X}")
print(f"LED15-8 should show {len(payloads) % 256} = {len(payloads) % 256:08b}")
