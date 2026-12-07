import random
import socket
import time

FPGA = ("192.168.1.250", 5000)     # FPGA 的 IP（家裡網段沒人用的位址）
N    = 100

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

rng = random.Random(1)
for i in range(N):
    payload = bytes(rng.randrange(256) for _ in range(rng.randint(18, 1000)))
    sock.sendto(payload, FPGA)
    time.sleep(0.01)

print(f"sent {N} UDP packets to {FPGA[0]}:{FPGA[1]}")
print(f"board LED15-8 should show {N % 256} = {N % 256:08b}")
