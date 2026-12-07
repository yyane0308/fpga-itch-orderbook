import random
import struct
import time

# ===== Mini-MDP3 格式常數 =====
SYNC           = 0xA5
TEMPLATE_TRADE = 48
SCHEMA_ID      = 1
VERSION        = 1
BLOCK_LEN      = 29                     # 成交本體長度
MSG_SIZE       = 2 + 8 + BLOCK_LEN      # MsgSize 本身 2 + SBE 標頭 8 + 本體 29 = 39
PRICE_SCALE    = 10**9                  # PRICE9：實際價格 = 尾數 × 10^-9
SECURITY_ID    = 1001                   # 假設的台指期商品代碼

BODY_FMT  = "<IQHHHHHQqiiIB"            # 小端序；byte 1〜51 共 51 bytes
BODY_LEN  = struct.calcsize(BODY_FMT)
FRAME_LEN = 1 + BODY_LEN + 1            # Sync + 內容 + Checksum = 53

BUY, SELL = 1, 2                        # AggressorSide


def xor_checksum(data: bytes) -> int:
    c = 0
    for b in data:
        c ^= b
    return c


def encode_trade(seq, rpt_seq, price_points, size, side) -> bytes:
    """把一筆成交編成 53 bytes 的 Mini-MDP3 封包。"""
    now = time.time_ns()
    body = struct.pack(
        BODY_FMT,
        seq,                            # MsgSeqNum
        now,                            # SendingTime
        MSG_SIZE, BLOCK_LEN, TEMPLATE_TRADE, SCHEMA_ID, VERSION,
        now,                            # TransactTime
        price_points * PRICE_SCALE,     # MDEntryPx（PRICE9）
        size,                           # MDEntrySize
        SECURITY_ID,
        rpt_seq,                        # RptSeq
        side,                           # AggressorSide
    )
    return bytes([SYNC]) + body + bytes([xor_checksum(body)])


def decode_frame(frame: bytes) -> dict:
    """參考模型：解析一個封包，格式不對就丟出例外。"""
    if len(frame) != FRAME_LEN:
        raise ValueError(f"length {len(frame)} != {FRAME_LEN}")
    if frame[0] != SYNC:
        raise ValueError("bad sync byte")
    body, chk = frame[1:-1], frame[-1]
    if xor_checksum(body) != chk:
        raise ValueError("checksum mismatch")

    (seq, sending_time, msg_size, block_len, template, schema, version,
     transact_time, px9, size, sec_id, rpt_seq, side) = struct.unpack(BODY_FMT, body)

    if template != TEMPLATE_TRADE or msg_size != MSG_SIZE:
        raise ValueError("unexpected template or size")

    return {
        "seq": seq,
        "price": px9 // PRICE_SCALE,    # 丟掉後 9 位，就是整數點數
        "size": size,
        "side": "BUY" if side == BUY else "SELL",
        "security_id": sec_id,
        "rpt_seq": rpt_seq,
        "transact_time": transact_time,
    }


class TickGenerator:
    """模擬台指期成交：價格隨機漫步，1 tick = 1 點。"""

    def __init__(self, start_price=23000, seed=None):
        self.rng = random.Random(seed)
        self.price = start_price
        self.seq = 0
        self.rpt_seq = 0

    def next_trade(self) -> bytes:
        self.seq += 1
        self.rpt_seq += 1
        self.price += self.rng.choice([-2, -1, -1, 0, 0, 0, 1, 1, 2])
        size = self.rng.choice([1, 1, 1, 2, 2, 3, 5, 10, 20])
        side = self.rng.choice([BUY, SELL])
        return encode_trade(self.seq, self.rpt_seq, self.price, size, side)


if __name__ == "__main__":
    gen = TickGenerator(seed=42)
    for _ in range(5):
        frame = gen.next_trade()
        msg = decode_frame(frame)       # 編碼後立刻解碼，確認來回一致
        print(frame.hex(" "))
        print(f"  seq={msg['seq']}  price={msg['price']}  size={msg['size']} {msg['side']}")
        print()
    print(f"frame length = {FRAME_LEN} bytes")
