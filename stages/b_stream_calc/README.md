# 階段 B：串流計算

在階段 A 的行情接收之上，對每一筆成交做串流計算：簡單移動平均（SMA）、指數移動平均（EMA）、成交量加權平均價（VWAP）比較器，再組成一個「EMA 交叉 + VWAP 濾網」策略。訊號產生後編成下單訊息經 UART 送回電腦，並在訊息裡附上以時脈週期數量測的延遲。

每個模組都先在模擬中與 Python 參考模型逐位元比對，最後整個策略上板驗證。本階段沒有使用任何 Vivado IP：SMA 的 BRAM 以 `(* ram_style = "block" *)` 推論，VWAP 的 DSP48 由 `*` 運算子推論。

## 檔案

| 檔案 | 用途 |
|---|---|
| `rtl/sma.v` | N 期 SMA（N = 2^LOG2N），BRAM 環形緩衝區 + running sum。只做模擬，最終策略沒有用到 |
| `rtl/ema.v` | EMA，α = 2^-K，以算術右移實作 |
| `rtl/vwap.v` | VWAP 比較器：輸出「價格是否高於 VWAP」，不做除法 |
| `rtl/strategy.v` | 策略：兩條 EMA + VWAP 比較器 + 交叉偵測 |
| `rtl/order_tx.v` | 下單訊息編碼器：17 bytes，逐 byte 交給 `uart_tx` |
| `rtl/top.v` | 頂層：`uart_rx`、`uart_tx`（都寫在這個檔案裡）、解析器、策略、延遲量測、LED |
| `tb/tb_sma.v`、`tb_ema.v`、`tb_vwap.v`、`tb_strategy.v` | 各模組的 testbench，與 Python 參考模型比對並量測延遲 |
| `xdc/top.xdc` | 腳位：時脈、UART 雙向、RGB、16 顆 LED（沒有七段顯示器） |

`top.v` 另外需要 `stages/a_uart_feed/rtl/mdp_parser.v`（原封不動重用，沒有複製到這裡）。

主機端 Python 放在 repo 的 `sw/python/`，都會 import 階段 A 的 `market_feed.py`：

| 腳本 | 用途 |
|---|---|
| `make_sma_stim.py` | 產生 `tb_sma`、`tb_ema`、`tb_vwap` 的測資（seed 5，500 筆） |
| `strategy_ref.py` | 策略的參考模型，與硬體逐位元一致 |
| `make_strategy_stim.py` | 產生 `tb_strategy` 的測資（seed 11，1000 筆） |
| `verify_strategy.py` | 上板驗證（seed 2026，1000 筆）：送行情、收下單、與參考模型比對 |

## 線上格式

輸入是階段 A 的 Mini-MDP3 成交訊息（53 bytes，見 [階段 A 的 README](../a_uart_feed/README.md)）。

### 下單訊息（FPGA → 電腦，17 bytes，小端序）

| Byte | 欄位 | 型別 |
|---|---|---|
| 0 | Sync `0xC3` | u8 |
| 1 | Side：1 = 買，2 = 賣 | u8 |
| 2–5 | 觸發這筆下單的 tick 序號 | u32 |
| 6–13 | 價格（PRICE9） | i64 |
| 14–15 | 延遲（時脈週期數） | u16 |
| 16 | Checksum：byte 1–15 的 XOR | u8 |

Python 的 `struct` 格式是 `"<BIqH"`（byte 1–15）。

### 定點數

- 內部直接用 PRICE9（點數 × 10⁹ 的整數），不轉成點數，所以不需要除以 10⁹。
- 計算模組的價格寬度是 48 位元無號（最大約 281,000 點）；`top.v` 取 `m_px9[47:0]`，數量取 `m_size[15:0]`。
- SMA 的總和是 48 + LOG2N 位元；EMA 內部多 1 位元當符號位。
- VWAP：p×v 64 位元、Σ(p×v) 80 位元、Σv 32 位元、p×Σv 80 位元。

## 策略規則

- 快線 EMA K = 2（α = 1/4），慢線 EMA K = 4（α = 1/16）；`up = 快線 > 慢線`。
- 買：`up` 由 0 變 1（黃金交叉），且價格 > VWAP。
- 賣：`up` 由 1 變 0（死亡交叉），且價格不高於 VWAP（實作是 `!above`，也就是 ≤）。
- 前 16 筆 tick（`WARMUP`）只更新均線與 `prev_up`，不下單。

## 設計說明

- **SMA 用 running sum**：新總和 = 舊總和 + 新價格 − 最舊價格，每筆 O(1)，延遲固定。N 取 2 的次方，除法變成右移。環形緩衝區初始全 0，暖機期不需要特別處理（`warm` 訊號表示已收滿 N 筆）。三級 pipeline：讀 BRAM 取最舊價格 → 更新總和並寫回 → 右移輸出。假設兩筆輸入之間至少間隔 2 個時脈。
- **EMA 用位移**：`ema += (price − ema) >>> K`，乘以 α 等於算術右移，不需要乘法器也不需要記憶體，1 個時脈完成。第一筆 tick 直接當初始值。
- **`>>` 的取整方向**：差值可能為負，Verilog 端必須用有號數與 `>>>`。Python 的 `>>` 對負數同樣是向下取整，兩邊才能逐位元一致；參考模型若寫成 `int(x / 2**k)` 會往 0 取整，負數時差 1。
- **VWAP 不做除法**：策略只需要知道價格在 VWAP 之上或之下，所以把 `price > Σ(p×v) / Σv` 交叉相乘成 `price × Σv > Σ(p×v)`（Σv 恆正）。四級 pipeline：p×v → 累加 → p×Σv → 比較。第 3 級用的必須是已經加上本筆數量的 Σv，以及同一筆的價格。48×16 與 48×32 的乘法都超過單一 DSP48 的 25×18，Vivado 會自動串接多個 DSP。
- **策略選 EMA 不選 SMA**：EMA 延遲最短、最省資源（BRAM 用量為 0）。VWAP 當順勢濾網，避免盤整時來回洗單。
- **延遲由最慢的路徑決定**：EMA 1 個時脈就好，VWAP 要 4 個；策略把這筆 tick 的序號與價格先存起來，等 VWAP 的 `out_valid` 再一起判斷，所以策略延遲 = VWAP 4 級 + 交叉判斷 1 級。
- **延遲量測**：`top.v` 有一個自由計數器 `cyc`，每次 `rx_valid` 記下 `t_in`（最後記到的就是 tick 最後一個 byte 的時間）；`sig_valid` 當下的 `cyc − t_in` 低 16 位元放進下單訊息。
- **延遲固定**：pipeline 的級數是固定的，所以每一筆下單的延遲都一樣，沒有抖動。真正的瓶頸在 UART：傳一筆 53 bytes 約 4.6 ms，約為計算延遲 70 ns 的 6 萬倍。

## 驗證

### Icarus Verilog（不需要 Vivado）

在 repo 根目錄執行：

```sh
sim/run.sh b_
```

會跑 `b_sma`、`b_ema`、`b_vwap`、`b_strategy` 四個測試。腳本先用 `make_sma_stim.py`、`make_strategy_stim.py` 在 `sim/build/` 產生測資，編譯前把 testbench 裡寫死的 Windows 路徑拿掉，repo 內的檔案不會被改動。

### Vivado 行為模擬

testbench 的 .mem 路徑以 `localparam` 寫死為 `C:/fpga/`。在該資料夾執行 `make_sma_stim.py` 與 `make_strategy_stim.py`（.mem 會寫到目前工作目錄），或自行修改 `localparam`；路徑要用正斜線。

| 腳本 | 產生的檔案 |
|---|---|
| `make_sma_stim.py` | `sma_stim.mem`（價格）、`sma_fast.mem`（8 期）、`sma_slow.mem`（32 期）、`ema_fast.mem`、`ema_slow.mem`、`vwap_size.mem`、`vwap_above.mem`、`vwap_pv.mem`、`vwap_v.mem` |
| `make_strategy_stim.py` | `strat_px.mem`、`strat_size.mem`、`strat_seq.mem`、`strat_orders.mem`（第 0 個字是筆數，之後每筆 4 個字） |

`tb_sma`、`tb_ema`、`tb_vwap` 每 20 個時脈送一筆，模擬時間約 100 μs；`tb_strategy` 約 200 μs，並檢查每筆下單的延遲是否相同。都需要 `run all`。

### 上板

燒錄 `top.v`（加上 `mdp_parser.v`、`strategy.v`、`ema.v`、`vwap.v`、`order_tx.v`）與 `xdc/top.xdc`，然後執行（序列埠寫死為 `COM3`，115200 baud，需要 `pyserial`）：

```sh
python sw/python/verify_strategy.py    # 1000 筆，約 5 秒
```

**每次執行前都要重新燒錄**，原因見「已知限制」。

| 指示 | 意義 |
|---|---|
| LED15–8 | 買單數（二進位） |
| LED7–0 | 賣單數（二進位） |
| RGB LD16 | 最後一筆下單的方向：買紅、賣綠（1/8 亮度） |

## 結果

| 測試 | 結果 | 延遲（時脈週期） |
|---|---|---|
| `tb_sma` | SMA(8)、SMA(32) 各 500 筆全部正確 | 3 |
| `tb_ema` | EMA(1/4)、EMA(1/16) 各 500 筆逐位元一致 | 1 |
| `tb_vwap` | `above`、Σ(p×v)、Σv 全部正確；500 筆中 58 筆高於 VWAP，總量 2531 口 | 4 |
| `tb_strategy`（seed 11） | 27 筆下單（24 買、3 賣）全部正確，延遲每次相同 | 5 |
| 上板 `verify_strategy.py`（seed 2026） | 15 筆下單（12 買、3 賣）全部正確，15 筆延遲全部相同 | 7（= 70 ns） |

整個系統的 7 個時脈 = 解析器驗證檢查碼並輸出 2 個 + 策略 5 個，起點是 tick 最後一個 byte 收完。上板後 LED11、10、1、0 亮（12 買、3 賣），RGB 亮紅（最後一筆是買）。

模擬與上板的下單數不同（27 與 15）是因為亂數種子不同，兩者各自都與 Python 參考模型一致。

資源用量（Vivado Report Utilization，整個策略設計，XC7A100T）：

| 資源 | 用量 | 可用 | 比例 |
|---|---|---|---|
| LUT | 747 | 63,400 | 1.2% |
| FF | 1,076 | 126,800 | 0.8% |
| DSP48 | 9 | 240 | 3.8% |
| BRAM | 0 | 135 | 0% |

其中 `u_strat` 佔 490 LUT 與全部 9 個 DSP，`u_parser` 158 LUT，`u_ord` 39 LUT、151 FF。

## 踩過的坑

- `tb_ema` 按 `run all` 沒有反應：testbench 檔案建立後沒有貼上內容，是空的（Scope 底下看不到 `u_fast`、`u_slow`）。新增 testbench 後，先存檔並確認 Sources 裡它底下有子模組，再 Set as Top。
- `tb_vwap` 啟動模擬時出現 `Spawn failed`：Vivado 在 Windows 上的偶發問題，與程式碼無關，再按一次 Run Behavioral Simulation 就好；不行的話 Reset Behavioral Simulation 或重開 Vivado。
- 模擬印出 PASS 但波形視窗是空的：新的模擬還沒有加入訊號，不影響結果。

## 已知限制

- 設計裡沒有 reset。EMA、Σ(p×v)、Σv、暖機計數與買賣單計數都會在板子上持續累積，而 `verify_strategy.py` 的參考模型每次都從頭算起，所以不重新燒錄就再跑一次會對不上。
- 買賣單計數各只有 8 位元，超過 255 會繞回。
- Σ(p×v) 與 Σv 是從上電累加到現在，沒有每日歸零，寬度（80 與 32 位元）是上限。
- `sma.v` 假設兩筆輸入之間至少間隔 2 個時脈；UART 行情的間隔是毫秒等級，沒有問題，但換成更快的輸入來源時要注意。
- `order_tx` 正在傳送時（`s_ready = 0`）若又有新訊號，那筆訊號不會被送出；`top.v` 沒有處理這個情況，目前靠 UART 行情間隔遠大於下單訊息傳送時間來避免。
- 階段 B、階段 A 都沒有留下 timing（WNS）數字。
