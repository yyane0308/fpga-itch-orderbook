# 階段 C：Nasdaq ITCH 5.0 Order Book（UART）

電腦端的行情模擬器產生 ITCH 5.0 訊息，經 UART 送進 Nexys A7-100T；FPGA 解析訊息、維護一本 order book，並在最佳買賣價（BBO）變動時把結果經 UART 回報。電腦端用同一份訊息餵 Python 參考模型，逐筆比對。

這個資料夾裡的 `book_core.v`、`bbo_tracker.v` 是**階段 C 的版本，沒有重置功能**。最終乙太網路系統（repo 根目錄 `rtl/book/`）用的是後來的版本，加了 epoch 標記的重置與 `up_clear` 訊號，說明見 [`docs/design.md`](../../docs/design.md)。

## 資料流

```text
電腦 (itch_feed.py)
   │ UART 115200 8N1：[0xA5][長度][ITCH 訊息][XOR]
   ▼
uart_rx ─► itch_parser ─► book_core ─► bbo_tracker ─► 變動偵測 + 合併 ─► bbo_tx ─► uart_tx
            邊收邊擷取     3 cycles      4 cycles        (top.v)          22 bytes
            欄位           委託單表      點陣圖 +                                    │
                           + 價位表      兩層優先編碼器                               ▼
                                                                          電腦 (verify_book.py)
```

解析完成到 BBO 輸出固定 3 + 4 = 7 個時脈，100 MHz 下為 70 ns。

## 檔案

| 檔案 | 內容 |
|---|---|
| `rtl/itch_parser.v` | UART 封裝 + ITCH A/E/X/D 解析，可每個時脈收一個 byte |
| `rtl/book_core.v` | 委託單表 + 買賣價位表，3 級 pipeline，輸出「哪一邊、哪個價位、新總量」 |
| `rtl/bbo_tracker.v` | 1,024 位元點陣圖 + 兩層優先編碼器，固定 4 個時脈輸出 BBO |
| `rtl/bbo_tx.v` | 22-byte BBO 回報編碼器（大端序） |
| `rtl/top.v` | 頂層；同一個檔案內含 `uart_rx`、`uart_tx`、`top` 三個 module |
| `xdc/top.xdc` | 時脈 E3、UART（C4 / D4）、LED[15:0] |
| `tb/tb_itch.v`、`tb_book.v`、`tb_bbo.v` | Vivado / Icarus testbench，一層一層往上加模組 |
| `cocotb/itch_top.v`、`test_book.py` | cocotb 用的頂層包裝（parser → book → BBO）與隨機測試 |
| `cocotb_smoke/counter.v`、`test_counter.py` | 確認 cocotb + Icarus 工具鏈可用的最小測試 |

電腦端腳本在 `sw/python/`（所有階段共用一個資料夾）：

| 腳本 | 用途 |
|---|---|
| `itch_feed.py` | 行情模擬器 `ItchSim` + 參考 order book `OrderBook`；直接執行是自我測試 |
| `make_itch_stim.py` | 產生 `tb_itch` 的測資 `itch_stim.mem`、`itch_expect.mem` |
| `make_book_stim.py` | 產生 `tb_book` / `tb_bbo` 的測資 `book_stim.mem`、`book_expect.mem`、`book_bbo.mem`、`book_final_bid.mem`、`book_final_ask.mem` |
| `scan_analysis.py` | 統計「最佳價位被清空後，線性搜尋要掃幾格」 |
| `verify_book.py` | 上板驗證：送行情、收 BBO 回報、與參考模型比對 |

## 線上格式

### UART 封裝（電腦 → FPGA）

| 位置 | 長度 | 內容 |
|---|---|---|
| 0 | 1 | Sync `0xA5` |
| 1–2 | 2 | ITCH 訊息長度（大端序） |
| 3– | len | ITCH 訊息 |
| 最後 | 1 | 檢查碼：長度 2 bytes 與訊息所有 bytes 的 XOR（不含 `0xA5`） |

封包總長 = 訊息長度 + 4：D = 23、X = 27、E = 35、A = 40 bytes。長度欄位為 0 或大於 64 時視為雜訊，回頭重新找 Sync；檢查碼錯誤或長度與訊息類型不符時丟棄，`err_count` 加 1。

### ITCH 5.0 子集（全部大端序）

共同標頭 11 bytes：`[0]` Message Type、`[1–2]` Stock Locate（固定 1）、`[3–4]` Tracking Number（0）、`[5–10]` Timestamp（午夜起算的奈秒，從 09:30:00 開始）。

| 類型 | 長度 | 標頭之後的欄位（byte 位移） |
|---|---|---|
| `A` Add Order | 36 | `[11–18]` Order Ref、`[19]` Side（`B` / `S`）、`[20–23]` Shares、`[24–31]` Stock（`"FPGA    "`）、`[32–35]` Price(4) |
| `E` Order Executed | 31 | `[11–18]` Order Ref、`[19–22]` Executed Shares、`[23–30]` Match Number |
| `X` Order Cancel | 23 | `[11–18]` Order Ref、`[19–22]` Cancelled Shares |
| `D` Order Delete | 19 | `[11–18]` Order Ref |

解析器只取出 type、ref、side、shares、price；`side` 與 `price` 只有 A 有，D 的 `shares` 為 0。

### BBO 回報（FPGA → 電腦，22 bytes，大端序）

| Byte | 欄位 | 說明 |
|---|---|---|
| 0 | Sync | `0x5B` |
| 1–4 | Seq | 處理完第幾則訊息後的 BBO（從 1 起） |
| 5–8 | Bid Price | Price(4)，沒有買單為 0 |
| 9–12 | Bid Qty | 最佳買價的總股數 |
| 13–16 | Ask Price | Price(4)，沒有賣單為 0 |
| 17–20 | Ask Qty | 最佳賣價的總股數 |
| 21 | Checksum | byte 1–20 的 XOR |

只在 BBO 有變動時送出。Python 端用 `">IIIII"` 解包。

## 簡化

- **單一股票**（`FPGA`），不看 Stock Locate。
- **1,024 個價位**：Price(4) 單位是 $0.0001，tick 為 100（$0.01），價位 0 = $95.00（`BASE = 950000`），價位 1023 = $105.23。價位表直接以價位編號當 BRAM 位址。
- **委託單表以 Order Ref 的最低 10 位元為位址**：真實 ITCH 的 8-byte 編號需要雜湊表或 CAM。這裡由模擬器保證不碰撞：編號是 `(count << 10) | slot`，slot 取自 1–1023 的空閒清單，單子消失後才歸還，所以同時存在的單子最低 10 位元一定不同，最多同時 1,023 張。

## 設計說明

- **邊收邊擷取**：不把整則訊息存進緩衝區，用 byte 計數器 `idx` 加上訊息類型判斷目前這個 byte 屬於哪個欄位，大端序欄位用左移累加（`ref_r <= {ref_r[55:0], in_data}`）。訊息類型在第 0 個 byte 的時脈沿才寫入，但依類型而定的欄位都從第 19 byte 起才開始，不會用到舊值。
- **價格 → 價位用 ×656 >> 16 取代 ÷100**：656 / 65536 = 0.01000977。價格是 100 的整數倍，設 `price − BASE = 100k`，則 `100k × 656 / 65536 = k + k/1024`；k 最大 1023，多出來的部分小於 1，取整後就是 k，完全精確。RTL 為 `prod = dpx[16:0] * 10'd656; lvl = prod[25:16]`。
- **三張表**：委託單表 1024 × 43 位元（`{side, lvl[9:0], shares[31:0]}`）；買、賣價位表各 1024 × 32 位元。都是同步讀寫，初始全 0。
- **3 級 pipeline**：(1) 用編號讀委託單表，Add 同時算出價位；(2) 決定影響哪一邊、哪個價位、加或減多少，讀價位表並寫回委託單表；(3) 加減後寫回價位表，輸出 `up_side / up_lvl / up_qty`。
- **「訊息至少間隔 3 個時脈」的假設**：沒有做 forwarding。兩則訊息太近又打到同一筆資料時，後一則會讀到還沒寫回的舊值。最短的封包是 23 bytes，就算每個時脈進一個 byte 也隔 23 個時脈，所以這裡安全；訊息背靠背進來的情況才需要資料轉發。
- **線性搜尋 vs 點陣圖 + 兩層優先編碼器**：最佳價位被清空時，線性往下一格一格找的延遲不固定，最壞 1,023 個時脈。`scan_analysis.py`（10 萬則訊息）的輸出是最佳價位被清空 364 次，搜尋距離平均、中位數、p99、最大值都是 1 格——平均很好，但沒有上限保證。改用 1,024 位元點陣圖（每個價位有沒有量），拆成 32 組 × 32 位元：第 1 層把每組 OR 成 1 位元，找最高（買）或最低（賣）的組；第 2 層在該組內找位元；價位 = `{組號, 組內位置}`。延遲與 book 的內容無關。
- **每次更新都重算 BBO**：不去判斷「這次更新有沒有動到最佳價」。編碼器延遲本來就固定，全部重算邏輯最簡單，也不會漏掉情況。
- **複製一份價位表**：`book_core` 價位表的讀取埠已被 pipeline 佔用，`bbo_tracker` 內另存一份 `bid_q` / `ask_q`，每次更新同步寫入，專門用來讀出最佳價位的總量。
- **行情合併（conflation）**：UART 送一筆回報的時間遠長於內部處理時間。`top.v` 只保留最新一筆待送的 BBO（`pend` / `pend_data`），舊的還沒送就被覆蓋時 `conflated` 加 1；回報帶 Seq，電腦端才能對到同一個時間點。最短的 ITCH 封包（23 bytes）比回報（22 bytes）長，理論上不會發生合併，這個機制只是保險。
- **LED**：LED15 = 收過錯誤封包，LED14 = 發生過合併，LED9–0 = 最佳買價的價位編號。

## 驗證

三層，都以 `itch_feed.py` 的 `OrderBook` 為參考模型。

### 1. Verilog testbench

從 repo 根目錄用 Icarus 執行（腳本會先跑對應的 `make_*_stim.py` 產生測資）：

```sh
sim/run.sh c_        # c_itch、c_book、c_bbo
```

在 Vivado 裡跑也可以：先執行 `make_itch_stim.py` / `make_book_stim.py`，把產生的 `.mem` 放到 testbench 寫死的路徑 `C:/fpga/`。

| 測試 | 待測模組 | 測資 | 結果 |
|---|---|---|---|
| `c_itch` (`tb_itch.v`) | parser | 3,000 則，其中第 1000 則故意弄壞、第 2000 則之前插入 15 個雜訊 bytes；每個時脈一個 byte | 100,539 bytes，2,999 則欄位全部正確（A=1,271 E=724 X=303 D=701），`err_count` = 1，PASS |
| `c_book` (`tb_book.v`) | parser + book | 5,000 則、166,779 bytes；逐筆比對 (side, lvl, qty)，最後比對整本 book | 5,000 次更新全對，2,048 格價位全對，更新延遲 3 個時脈，PASS |
| `c_bbo` (`tb_bbo.v`) | parser + book + BBO | 同上，再加每則訊息之後的預期 BBO | 5,000 次 BBO 全對；book 更新 → BBO 4 個時脈、解析完成 → BBO 7 個時脈，變動 0 次；最終 7,266 @ 價位 502（$100.02）/ 1,907 @ 價位 503（$100.03），PASS |

### 2. cocotb 隨機測試

環境（Linux）：

```sh
conda create -n fpga python=3.11 -y
conda activate fpga
pip install cocotb pytest
sudo apt install -y iverilog
```

實際使用的版本：cocotb 2.1.0、Icarus Verilog 12.0。

```sh
cd stages/c_orderbook_uart/cocotb_smoke && python test_counter.py   # 先確認工具鏈
cd stages/c_orderbook_uart/cocotb && python test_book.py
```

`test_counter.py` 是計數器的最小測試（`count: 0 -> 10`，PASS）。`test_book.py` 有兩個測試，每則訊息之後的 BBO 都與參考模型比對，結束後直接讀出 `u_book.bid_mem` / `ask_mem` 共 2,048 格逐格比對，並檢查 `err_count` 為 0：

| 測試 | 內容 | 結果 |
|---|---|---|
| `random_full_speed` | 20,000 則，每個時脈一個 byte 不停頓 | 661,513 bytes，BBO 20,000 / 20,000，價位表 2,048 / 2,048，PASS |
| `random_with_gaps` | 10,000 則，每個 byte 前以 30% 機率反覆插入閒置時脈 | 330,772 bytes，BBO 10,000 / 10,000，價位表 2,048 / 2,048，PASS |

### 3. 上板

合成、燒錄 `rtl/` + `xdc/top.xdc` 後，在電腦端執行（需要 pyserial；序列埠寫在腳本開頭，`PORT = "COM3"`，115200）：

```sh
cd sw/python && python verify_book.py
```

腳本一次送出 2,000 則訊息，收回所有 BBO 回報，依 Seq 與參考模型比對。回報的結果：

```text
sent 2000 ITCH messages (67618 bytes)
BBO changed 924 times, received 924 reports (0 conflated)
mismatches: 0, final BBO matches: True
final BBO (after msg 1995): 1305 @ $99.97  /  5398 @ $99.98
PASS
```

結束時 LED 8、7、6、5、4、0 亮（= 497，即 $99.97 的價位編號），LED15、LED14 不亮。

## 踩過的坑

- **模擬器要調到最佳價位真的會被清空**。`itch_feed.py` 的自我測試（20,000 則）第 1 版同時活單衝到 1,023 張，book 太厚；第 2 版仍有 723 張，最佳價位被清空 0 次，等於沒測到「找下一個最佳價」。最後的版本：活單少於 200 張時 Add 機率 50%、否則 30%，Add 掛在最佳價後 0–20 檔、價差大於 1 檔時 30% 機率往內縮，Execute 一定打在最佳價且一半機會整張吃光。結果是最多 215 張活單、最佳價位被清空 79 次、最大價差 4 檔。
- **cocotb 的 timescale 錯誤**：`ValueError: Bad period: Unable to accurately represent 10(ns) with the simulator precision of 1e0`。`.v` 檔沒有寫 `` `timescale ``，Icarus 預設精度是 1 秒。解法是在 `runner.build()` 加 `timescale=("1ns", "1ps")`，不改 RTL。
- **cocotb 的測試共用同一次模擬**：第二個測試從第 0 筆 BBO 就不符，價位表有 22 / 2,048 格不同。原因是兩個測試依序在同一次模擬裡跑，BRAM 還留著前一個測試的 book。解法是對每個測試名稱各呼叫一次 `runner.test(..., test_filter=name)`，各跑一次獨立模擬。
- **上板每次執行前要重新燒錄**：同樣的原因，order book 沒有重置，會留著上一次的委託單。

## 已知限制

- 沒有重置：`book_core` / `bbo_tracker` 只能靠重新載入 bitstream 清空（後來的版本已補上，見 `docs/design.md`）。
- 訊息間隔少於 3 個時脈且打到同一筆資料時結果會錯（沒有 forwarding）。
- 單一股票、1,024 個價位、最多同時 1,023 張委託單；超出範圍的價格或會碰撞的編號不處理，正確性仰賴模擬器的保證。
- 只處理 A / E / X / D 四種訊息。
- 這個階段沒有記錄 timing（WNS）與資源用量。
