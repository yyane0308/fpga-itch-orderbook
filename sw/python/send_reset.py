import socket
import struct
import time

FPGA    = ("192.168.1.250", 5000)
SESSION = f"RST{int(time.time()) % 10_000_000:07d}".encode()      # 10 bytes

sys_event = b"S" + struct.pack(">HH", 0, 0) + (0).to_bytes(6, "big") + b"O"
packet    = SESSION + struct.pack(">QH", 1, 1) + struct.pack(">H", len(sys_event)) + sys_event

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.sendto(packet, FPGA)

print(f"sent System Event 'O' in session {SESSION.decode()}")
print(f"UDP payload ({len(packet)} bytes): {packet.hex(' ')}")
