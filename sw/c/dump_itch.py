# 用 Python 市場模擬器產生 ITCH 訊息檔，並算出參考模型的 BBO 雜湊
import struct
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "python"))
from itch_feed import ItchSim, OrderBook, decode_frame, BASE, TICK

N = int(sys.argv[1]) if len(sys.argv) > 1 else 200_000

sim, book = ItchSim(seed=7), OrderBook()
out, recs = bytearray(), bytearray()
for _ in range(N):
    f = sim.next_frame()
    msg = f[3:-1]                                   # 去掉 UART 的 Sync、長度、檢查碼
    out += struct.pack(">H", len(msg)) + msg
    book.apply(decode_frame(f))
    bp, bq, ap, aq = book.bbo()
    recs += struct.pack(">BHIBHI",
                        1 if bp else 0, (bp - BASE) // TICK if bp else 0, bq,
                        1 if ap else 0, (ap - BASE) // TICK if ap else 0, aq)

Path("itch_msgs.bin").write_bytes(out)
print(f"{N} messages, {len(out)} bytes -> itch_msgs.bin")
print(f"expected BBO hash: {zlib.crc32(bytes(recs)):08X}")
