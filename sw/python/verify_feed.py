import struct
import time
import serial
from market_feed import TickGenerator, BODY_FMT

PORT = "COM3"
N    = 300

REPORT_SYNC = 0x5A
REPORT_FMT  = "<IqiiIB"                              # seq, px9, size, secid, rptseq, side
REPORT_LEN  = 1 + struct.calcsize(REPORT_FMT) + 1    # 27


def xor_all(data: bytes) -> int:
    c = 0
    for b in data:
        c ^= b
    return c


def parse_reports(data: bytes):
    """從回傳的位元組串流切出回報封包。"""
    reports, bad, i = [], 0, 0
    while i + REPORT_LEN <= len(data):
        if data[i] != REPORT_SYNC:
            i += 1
            continue
        frame = data[i:i + REPORT_LEN]
        if xor_all(frame[1:]) != 0:
            bad += 1
            i += 1
            continue
        reports.append(struct.unpack(REPORT_FMT, frame[1:-1]))
        i += REPORT_LEN
    return reports, bad


# ===== 產生行情，並記下參考模型的預期結果 =====
gen      = TickGenerator(start_price=23000, seed=99)
stream   = bytearray()
expected = []

for i in range(N):
    if i == 100:
        gen.seq += 2                       # 模擬掉了 2 個封包
    frame = bytearray(gen.next_trade())
    if i == 200:
        frame[35] ^= 0xFF                  # 壞掉的封包：FPGA 應該丟棄、不回報
        stream.extend(frame)
        continue
    stream.extend(frame)
    f = struct.unpack(BODY_FMT, bytes(frame[1:-1]))
    expected.append((f[0], f[8], f[9], f[10], f[11], f[12]))

# ===== 送出並收回 =====
with serial.Serial(PORT, 115200, timeout=0.5) as ser:
    ser.set_buffer_size(rx_size=65536, tx_size=65536)
    ser.reset_input_buffer()

    t0 = time.perf_counter()
    ser.write(stream)

    data = bytearray()
    need = len(expected) * REPORT_LEN
    while len(data) < need and time.perf_counter() - t0 < 10:
        data += ser.read(4096)
    elapsed = time.perf_counter() - t0

# ===== 逐筆比對 =====
reports, bad = parse_reports(bytes(data))
mismatch = sum(1 for a, b in zip(reports, expected) if a != b)

print(f"sent {N} frames ({len(stream)} bytes) in {elapsed:.2f} s")
print(f"expected reports: {len(expected)}, received: {len(reports)}, corrupted: {bad}")
print(f"field mismatches: {mismatch}")
for idx, (a, b) in enumerate(zip(reports, expected)):
    if a != b:
        print(f"  first mismatch at #{idx}: got {a}, expected {b}")
        break

ok = (len(reports) == len(expected) and mismatch == 0 and bad == 0)
print("PASS" if ok else "FAIL")
