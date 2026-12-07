# 階段 A：UART 行情接收

電腦用 Python 產生模擬的成交行情，經 USB-UART 送進 Nexys A7-100T。FPGA 把位元組串流解析成成交訊息，把最新成交價顯示在七段顯示器上，並把解析結果編成回報封包送回電腦逐筆比對。

行情格式是自訂的 Mini-MDP3，欄位排列參考 CME MDP 3.0（SBE 二進位編碼）。選它而不選 Binance 這類 JSON 行情，是因為 JSON 是不定長文字，不適合 FPGA；SBE 的欄位位置固定，直接切片就能取值。

本階段沒有使用任何 Vivado IP，時脈直接用板上的 100 MHz（`CLK100MHZ`，在 XDC 裡自己 `create_clock`）。

## 檔案

| 檔案 | 用途 |
|---|---|
| `rtl/mdp_parser.v` | Mini-MDP3 解析器：位元組串流 → 成交訊息（valid/ready 輸出），含統計計數器。階段 B 原封不動重用 |
| `rtl/bin2bcd.v` | Double Dabble：64 位元二進位 → 20 位數 BCD |
| `rtl/report_tx.v` | 回報編碼器：一筆解析結果 → 27 bytes，逐 byte 交給 `uart_tx` |
| `rtl/top.v` | 最終版頂層：`uart_rx`、`uart_tx`（都寫在這個檔案裡）、解析器、回報、七段顯示、LED |
| `rtl/top_display.v` | 里程碑 1 的頂層：只有接收與七段顯示，沒有回報（`m_ready` 固定接 1） |
| `tb/tb_parser.v` | 解析器 testbench，與 Python 參考模型比對 |
| `tb/tb_bcd.v` | `bin2bcd` testbench：4 個邊界值 + 1000 個隨機數 |
| `tb/tb_report.v` | `report_tx` + `uart_tx` testbench：連送 3 筆，檢查 81 bytes |
| `xdc/top.xdc` | 最終版腳位（時脈、UART 雙向、七段、RGB、16 顆 LED） |
| `xdc/top_display.xdc` | 里程碑 1 腳位（比 `top.xdc` 少一行 `UART_RXD_OUT`） |

主機端 Python 放在 repo 的 `sw/python/`：

| 腳本 | 用途 |
|---|---|
| `market_feed.py` | 編碼、參考解碼、`TickGenerator`（隨機成交產生器）；直接執行會印出 5 筆範例 |
| `make_stim.py` | 產生 `tb_parser` 用的 `stim.mem`、`expect.mem` |
| `live_feed.py` | 上板展示：每 0.1 秒送一筆，共 200 筆 |
| `verify_feed.py` | 上板端對端驗證：連續送 300 筆，收回報逐欄比對 |

## 線上格式

全部小端序。UART 設定為 115200 baud、8N1（`CLKS_PER_BIT = 868`）。

### Mini-MDP3 成交訊息（電腦 → FPGA，53 bytes）

| Byte | 欄位 | 型別 | 說明 |
|---|---|---|---|
| 0 | Sync | u8 | 固定 `0xA5`，用來在 UART 串流裡找訊息開頭 |
| 1–4 | MsgSeqNum | u32 | 封包序號，用來偵測掉封包 |
| 5–12 | SendingTime | u64 | Unix 奈秒 |
| 13–14 | MsgSize | u16 | 39（2 + SBE 標頭 8 + 本體 29） |
| 15–16 | BlockLength | u16 | 29 |
| 17–18 | TemplateID | u16 | 48（成交） |
| 19–20 | SchemaID | u16 | 1 |
| 21–22 | Version | u16 | 1 |
| 23–30 | TransactTime | u64 | Unix 奈秒 |
| 31–38 | MDEntryPx | i64 | PRICE9：點數 × 10⁹ |
| 39–42 | MDEntrySize | i32 | 口數 |
| 43–46 | SecurityID | i32 | 1001（假設的台指期商品代碼） |
| 47–50 | RptSeq | u32 | 商品更新序號 |
| 51 | AggressorSide | u8 | 1 = 買方主動（外盤），2 = 賣方主動（內盤） |
| 52 | Checksum | u8 | byte 1–51 的 XOR |

Sync 與 Checksum 不屬於 MDP3，是自己加的，充當 UART 上的簡易傳輸層。Python 的 `struct` 格式是 `"<IQHHHHHQqiiIB"`（byte 1–51）。

### 回報封包（FPGA → 電腦，27 bytes）

| Byte | 欄位 | 型別 |
|---|---|---|
| 0 | Sync `0x5A` | u8 |
| 1–4 | MsgSeqNum | u32 |
| 5–12 | MDEntryPx（PRICE9） | i64 |
| 13–16 | MDEntrySize | i32 |
| 17–20 | SecurityID | i32 |
| 21–24 | RptSeq | u32 |
| 25 | AggressorSide | u8 |
| 26 | Checksum：byte 1–25 的 XOR | u8 |

Python 格式 `"<IqiiIB"`。回報只有 27 bytes：輸入一筆 53 bytes 約 4.6 ms，回報約 2.3 ms，輸出永遠比輸入快，不會塞車。

### 定點數

價格在 FPGA 內部一律以 PRICE9 整數尾數處理（小數點在右邊第 9 位），不轉成點數，所以不需要除以 10⁹。顯示時把 64 位元價格轉成 20 位數 BCD，丟掉最後 9 位，取接下來的 8 位數（`px_bcd[4*9 +: 32]`）送七段顯示器，前導零消隱。

## 設計說明

- **小端序 + 右移暫存器**：Sync 之後的 52 bytes 從高位推進 416 位元的移位暫存器（`buffer <= {in_data, buffer[415:8]}`）。收完後 byte k 落在 `buffer[(k-1)*8 +: 寬度]`，直接切片就是正確數值，不必反轉位元組。編碼器是鏡像：欄位由低到高串成一長串，每次送出最低 8 位元再右移。
- **檢查碼**：Checksum 是 byte 1–51 的 XOR，所以把 byte 1–52 全部 XOR 起來應該等於 0。解析器只要一路 XOR，不必記住哪個 byte 是檢查碼。
- **解析器狀態機**：`HUNT`（找 `0xA5`）→ `COLLECT`（收 52 bytes）→ `CHECK`（檢查碼為 0，且 MsgSize = 39、BlockLength = 29、TemplateID = 48）。不合格就累加 `err_count` 並回到 `HUNT` 重新同步。序號不連續時累加 `gap_count`；下游沒收走上一筆時累加 `drop_count`。
- **valid/ready 與背壓**：`valid` 與 `ready` 同為 1 的那個時脈才算完成一次交接。最終版把解析器的 `m_ready` 接到 `report_tx` 的 `s_ready = !sending`，七段顯示與 BCD 轉換改由 `fire = m_valid && m_ready` 觸發。
- **Double Dabble**：BCD 每一位數若 ≥ 5 就先加 3，再整串左移 1 位，重複 64 次。每個時脈只處理 1 位元，一次轉換 64 個時脈（0.64 μs），用時間換面積；行情間隔是毫秒等級，綽綽有餘。

## 驗證

### Icarus Verilog（不需要 Vivado）

在 repo 根目錄執行：

```sh
sim/run.sh a_
```

會跑 `a_parser`、`a_bcd`、`a_report` 三個測試。腳本先用 `sw/python/make_stim.py` 在 `sim/build/` 產生測資，編譯前把 testbench 裡寫死的 Windows 路徑拿掉，repo 內的檔案不會被改動。

### Vivado 行為模擬

`tb_parser.v` 的 `STIM_FILE`、`EXPECT_FILE` 寫死為 `C:/fpga/` 底下的檔案。在該資料夾執行 `make_stim.py`（.mem 會寫到目前工作目錄），或自行修改這兩個 `localparam`；Verilog 字串裡的路徑要用正斜線。`tb_bcd`、`tb_report` 不需要測資檔；`tb_report` 用到 `top.v` 裡的 `uart_tx`。`tb_parser` 模擬時間約 275 μs，需要 `run all`。

`make_stim.py` 的測資：20 筆正常 + 1 筆壞封包（byte 35 被反相）+ 10 筆 + 15 個雜訊 byte + 10 筆 + 序號跳號 + 10 筆。

### 上板

燒錄 `top.v` + `top.xdc` 後，在電腦端執行（序列埠寫死為 `COM3`，需要 `pyserial`）：

```sh
python sw/python/live_feed.py      # 每 0.1 秒一筆，共 200 筆
python sw/python/verify_feed.py    # 300 筆連續送出，逐筆比對回報
```

| 指示 | 意義 |
|---|---|
| 七段顯示器 | 最新成交價（點數） |
| LED15–8 | 有效訊息數的低 8 位元 |
| LED7–4 | 錯誤數（格式或檢查碼）的低 4 位元 |
| LED3–0 | 序號缺號次數的低 4 位元 |
| RGB LD16 | 最新一筆：外盤紅、內盤綠（1/8 亮度） |

`verify_feed.py` 會在迴圈索引 100（0 起算）那一筆之前讓序號多跳 2，並把索引 200 那一筆弄壞（byte 35 反相），FPGA 應該丟棄壞封包、不回報。

## 結果

| 項目 | 結果 |
|---|---|
| `tb_parser` | 串流 2718 bytes，50 筆訊息、1 個錯誤、2 次缺號，與 Python 參考模型一致 |
| `tb_bcd` | 1004 筆轉換全部正確（Icarus） |
| `tb_report` | 3 筆回報、81 bytes 全部正確；後 2 筆遇到背壓，`s_ready` 有兩段被拉低 |
| `live_feed.py` 上板 | LED15、14、11 亮（= 200 筆），錯誤 0、缺號 0；七段顯示 23014，與終端機最後一筆相同 |
| `verify_feed.py` 上板 | 送 300 筆（15,900 bytes），收到 299 筆回報、欄位錯誤 0、壞封包被丟棄；耗時 1.57 秒，其中約 1.38 秒是 UART 傳輸本身 |
| `verify_feed.py` 後的板子 | LED13、11、9、8 亮（299 的低 8 位元 = 43）、LED4 亮（錯誤 1）、LED1 亮（缺號 2）；七段顯示 22967 |

缺號是 2 次：一次來自刻意跳號，一次來自被丟棄的壞封包（它也佔了一個序號）。

## 踩過的坑

- testbench 讀不到 .mem 時，`tb_parser` 第一行會顯示 0 bytes；先檢查路徑與正斜線。
- `market_feed.py` 自測輸出的前兩筆 SendingTime 可能相同，是 Windows 時鐘解析度不夠細，不影響功能。
- 板子上的計數器會累積：不重新燒錄就再跑一次 Python，LED 數字會疊加，而且因為序號從頭開始，會多算一次缺號。Python 端的 PASS 判定不受影響。

## 已知限制

- 設計裡沒有 reset；要把計數器歸零只能重新燒錄。
- LED 只顯示計數器的低位元（訊息數 8 位元、錯誤與缺號各 4 位元），超過就會繞回。
- `drop_count` 沒有接到任何輸出。
- Sync 與 Checksum 只是 UART 上的簡易傳輸層，階段 D 改用 UDP 後拿掉。
- `uart_rx`、`uart_tx` 沒有獨立檔案，寫在各個 `top.v` 裡。
