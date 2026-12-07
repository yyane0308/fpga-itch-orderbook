import random
import socket
import time

LOCAL_IP = "192.168.50.1"          # 電腦連板子那張網卡的 IP
FPGA     = ("192.168.50.2", 5000)
N        = 100

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind((LOCAL_IP, 0))           # 確保從連板子的網卡送出

rng = random.Random(1)
for i in range(N):
    payload = bytes(rng.randrange(256) for _ in range(rng.randint(18, 1000)))
    sock.sendto(payload, FPGA)
    time.sleep(0.01)

print(f"sent {N} UDP packets to {FPGA[0]}:{FPGA[1]}")
print(f"board LED15-8 should show {N % 256} = {N % 256:08b}")
