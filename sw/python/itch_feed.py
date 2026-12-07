import random
import struct
from collections import Counter

# ===== 常數 =====
SYNC     = 0xA5
LOCATE   = 1
STOCK    = b"FPGA    "                 # 8 bytes，右邊補空白
TICK     = 100                         # $0.01，Price(4) 單位是 $0.0001
BASE     = 950_000                     # $95.0000，價位 0 的價格
N_LEVELS = 1024                        # 價位數（BRAM 深度）
HIGH     = BASE + (N_LEVELS - 1) * TICK
MID      = 1_000_000                   # $100.0000
N_SLOTS  = 1024                        # 委託單表大小（編號最低 10 位元）

MSG_LEN = {"A": 36, "E": 31, "X": 23, "D": 19}


def xor_all(data: bytes) -> int:
    c = 0
    for b in data:
        c ^= b
    return c


# ===== 編碼（大端序，照 ITCH 5.0 規格） =====
def _header(t: str, ts: int) -> bytes:
    # Message Type(1) + Stock Locate(2) + Tracking Number(2) + Timestamp(6)
    return t.encode() + struct.pack(">HH", LOCATE, 0) + ts.to_bytes(6, "big")


def enc_add(ts, ref, side, shares, price):
    return _header("A", ts) + struct.pack(">Q", ref) + side.encode() + \
           struct.pack(">I", shares) + STOCK + struct.pack(">I", price)


def enc_exec(ts, ref, shares, match):
    return _header("E", ts) + struct.pack(">QIQ", ref, shares, match)


def enc_cancel(ts, ref, shares):
    return _header("X", ts) + struct.pack(">QI", ref, shares)


def enc_delete(ts, ref):
    return _header("D", ts) + struct.pack(">Q", ref)


def frame(msg: bytes) -> bytes:
    """UART 封裝：Sync + 長度 + ITCH 訊息 + 檢查碼（長度和訊息的 XOR）。"""
    body = struct.pack(">H", len(msg)) + msg
    return bytes([SYNC]) + body + bytes([xor_all(body)])


# ===== 解碼 =====
def decode_msg(msg: bytes) -> dict:
    t = chr(msg[0])
    if len(msg) != MSG_LEN.get(t, -1):
        raise ValueError(f"bad length {len(msg)} for type {t!r}")
    ts  = int.from_bytes(msg[5:11], "big")
    ref = struct.unpack(">Q", msg[11:19])[0]
    m = {"type": t, "ts": ts, "ref": ref}
    if t == "A":
        m["side"]   = chr(msg[19])
        m["shares"] = struct.unpack(">I", msg[20:24])[0]
        m["price"]  = struct.unpack(">I", msg[32:36])[0]
    elif t in ("E", "X"):
        m["shares"] = struct.unpack(">I", msg[19:23])[0]
    return m


def decode_frame(f: bytes) -> dict:
    if f[0] != SYNC:
        raise ValueError("bad sync")
    n = struct.unpack(">H", f[1:3])[0]
    if len(f) != n + 4 or xor_all(f[1:-1]) != f[-1]:
        raise ValueError("bad length or checksum")
    return decode_msg(f[3:-1])


# ===== 參考 order book（以價位彙總） =====
class OrderBook:
    def __init__(self):
        self.orders = {}                          # ref -> [side, price, shares]
        self.levels = {"B": {}, "S": {}}          # side -> {price: 總股數}

    def apply(self, m: dict):
        t = m["type"]
        if t == "A":
            self.orders[m["ref"]] = [m["side"], m["price"], m["shares"]]
            lv = self.levels[m["side"]]
            lv[m["price"]] = lv.get(m["price"], 0) + m["shares"]
        elif t in ("E", "X"):
            self._reduce(m["ref"], m["shares"])
        elif t == "D":
            self._reduce(m["ref"], self.orders[m["ref"]][2])

    def _reduce(self, ref, n):
        side, px, sh = self.orders[ref]
        lv = self.levels[side]
        lv[px] -= n
        if lv[px] == 0:
            del lv[px]
        if sh - n == 0:
            del self.orders[ref]
        else:
            self.orders[ref][2] = sh - n

    def bbo(self):
        """(最佳買價, 買量, 最佳賣價, 賣量)，沒有單就是 0。"""
        bids, asks = self.levels["B"], self.levels["S"]
        bp = max(bids) if bids else 0
        ap = min(asks) if asks else 0
        return (bp, bids.get(bp, 0), ap, asks.get(ap, 0))


# ===== 市場模擬器 =====
class ItchSim:
    def __init__(self, seed=None):
        self.rng   = random.Random(seed)
        self.book  = OrderBook()
        self.free  = list(range(1, N_SLOTS))      # 可用的委託單槽位（不用 0）
        self.count = 0
        self.ts    = 34_200_000_000_000           # 09:30:00，午夜起算的奈秒
        self.match = 0

    def _new_ref(self):
        slot = self.free.pop(self.rng.randrange(len(self.free)))
        self.count += 1
        return (self.count << 10) | slot          # 看起來遞增，最低 10 位元 = 槽位

    def _emit(self, msg):
        m = decode_msg(msg)
        self.book.apply(m)
        if m["ref"] not in self.book.orders and m["type"] != "A":
            self.free.append(m["ref"] & (N_SLOTS - 1))   # 單子消失，歸還槽位
        return frame(msg)

    def _random_order(self, side=None, price=None):
        cands = [r for r, (s, p, _) in self.book.orders.items()
                 if (side is None or s == side) and (price is None or p == price)]
        return self.rng.choice(cands)

    def _add(self):
        side = self.rng.choice("BS")
        bp, _, ap, _ = self.book.bbo()
        k = min(int(self.rng.expovariate(0.5)), 20)          # 掛在最佳價後面幾檔
        wide = bp and ap and ap - bp > TICK                  # 價差大於 1 檔
        improve = wide and self.rng.random() < 0.3           # 往內縮小價差

        if side == "B":
            if improve:
                px = bp + TICK
            elif bp:
                px = bp - k * TICK
            elif ap:
                px = ap - TICK - k * TICK
            else:
                px = MID - k * TICK
        else:
            if improve:
                px = ap - TICK
            elif ap:
                px = ap + k * TICK
            elif bp:
                px = bp + TICK + k * TICK
            else:
                px = MID + TICK + k * TICK

        px = max(BASE, min(HIGH, px))
        shares = self.rng.choice([100, 100, 200, 300, 500, 1000])
        return enc_add(self.ts, self._new_ref(), side, shares, px)

    def _execute(self):
        bp, _, ap, _ = self.book.bbo()
        sides = [s for s, p in (("B", bp), ("S", ap)) if p]
        side  = self.rng.choice(sides)
        ref   = self._random_order(side, bp if side == "B" else ap)   # 成交一定發生在最佳價
        sh    = self.book.orders[ref][2]
        n     = sh if self.rng.random() < 0.5 else self.rng.randint(1, sh)   # 一半機會整張吃光
        self.match += 1
        return enc_exec(self.ts, ref, n, self.match)

    def _cancel(self):
        ref = self._random_order()
        sh  = self.book.orders[ref][2]
        if sh == 1:
            return enc_delete(self.ts, ref)
        return enc_cancel(self.ts, ref, self.rng.randint(1, sh - 1))

    def _delete(self):
        return enc_delete(self.ts, self._random_order())

    def next_frame(self) -> bytes:
        self.ts += self.rng.randint(100, 5000)
        live  = len(self.book.orders)
        p_add = 0.50 if live < 200 else 0.30     # 維持大約 200 張活單
        r = self.rng.random()
        if live < 40 or (r < p_add and self.free):
            msg = self._add()
        elif r < p_add + 0.25:
            msg = self._execute()
        elif r < p_add + 0.35:
            msg = self._cancel()
        else:
            msg = self._delete()
        return self._emit(msg)


# ===== 自我測試 =====
if __name__ == "__main__":
    N    = 20_000
    sim  = ItchSim(seed=1)
    book = OrderBook()                 # 獨立的 book，只吃解碼後的線上位元組
    types, sizes = Counter(), Counter()
    bbo_changes, last, max_live, max_spread, level_clears = 0, None, 0, 0, 0

    for i in range(N):
        f = sim.next_frame()
        m = decode_frame(f)
        book.apply(m)
        types[m["type"]] += 1
        sizes[len(f)] += 1

        b = book.bbo()
        assert b[0] == 0 or b[2] == 0 or b[0] < b[2], f"crossed book at msg {i}"
        if b != last:
            bbo_changes += 1
            if last and ((last[0] and b[0] < last[0]) or (last[2] and b[2] > last[2])):
                level_clears += 1        # 最佳買價下降或最佳賣價上升 = 最佳價位被清空
            last = b
        max_live = max(max_live, len(book.orders))
        if b[0] and b[2]:
            max_spread = max(max_spread, (b[2] - b[0]) // TICK)

    assert book.levels == sim.book.levels and book.orders == sim.book.orders

    print(f"{N} messages: " + ", ".join(f"{t}={types[t]}" for t in "AEXD"))
    print(f"frame sizes (bytes): {dict(sorted(sizes.items()))}")
    print(f"BBO changed {bbo_changes} times, best level cleared {level_clears} times")
    print(f"max live orders {max_live}, max spread {max_spread} ticks")

    bp, bq, ap, aq = book.bbo()
    print(f"\nfinal BBO: {bq} @ ${bp / 10000:.2f}  /  {aq} @ ${ap / 10000:.2f}")
    print("\n     BID              ASK")
    bids = sorted(book.levels["B"].items(), reverse=True)[:5]
    asks = sorted(book.levels["S"].items())[:5]
    for (bpx, bqty), (apx, aqty) in zip(bids, asks):
        print(f"{bqty:6d} @ {bpx / 10000:6.2f}    {aqty:6d} @ {apx / 10000:6.2f}")