import random
import string
import serial

PORT = "COM3"
N = 1000

chars = string.ascii_letters + string.digits + " .,!?"
data = "".join(random.choice(chars) for _ in range(N)).encode()
expected = bytes(c for c in data.upper() for _ in range(2))   # 轉大寫、每個字元兩次

with serial.Serial(PORT, 115200, timeout=3) as ser:
    ser.reset_input_buffer()
    ser.write(data)
    echo = ser.read(len(expected))

bad = sum(1 for a, b in zip(echo, expected) if a != b)
print(f"sent {len(data)} bytes, expected {len(expected)}, received {len(echo)}")
print(f"mismatched bytes: {bad}")
print("PASS" if echo == expected else "FAIL")
