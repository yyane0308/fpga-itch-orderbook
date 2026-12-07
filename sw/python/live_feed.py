import time
import serial
from market_feed import TickGenerator, decode_frame

PORT     = "COM3"
N        = 200       # 送幾筆成交
INTERVAL = 0.1       # 每筆間隔秒數

gen = TickGenerator(start_price=23000, seed=2026)

with serial.Serial(PORT, 115200) as ser:
    for i in range(N):
        frame = gen.next_trade()
        msg = decode_frame(frame)
        ser.write(frame)

        side = "外盤" if msg["side"] == "BUY" else "內盤"
        print(f"#{msg['seq']:4d} {msg['price']:6d} {msg['size']:3d} 口  {side}")
        time.sleep(INTERVAL)

print(f"\n送出 {N} 筆，板子上 LED15–8 應顯示 {N % 256}（二進位）")
