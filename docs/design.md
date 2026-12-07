# 最終系統設計說明

> [English version](design.en.md)

本文說明頂層 `rtl/` 的乙太網路行情系統：MoldUDP64 / ITCH 5.0 行情經 100 Mbps RMII 進入 FPGA，更新硬體 order book，最佳買賣價（BBO）有變動時以 UDP 封包回報。板子是 Nexys A7-100T（PHY 為 LAN8720A），全部以 Verilog 撰寫。

相關文件：延遲數據與軟體對照組 [latency.md](latency.md)；環境與上板步驟 [setup.md](setup.md)；演進與除錯紀錄 [stages/d_ethernet_milestones/README.md](../stages/d_ethernet_milestones/README.md)。

## 1. 架構

```text
 ETH_CRSDV / ETH_RXD[1:0]                      （clk50 上升沿先打一拍）
        │
        ▼
   rmii_rx            dibit → byte，偵測前導碼 / SFD / 幀結束
        │ data, valid, sof, eof
        ▼
   udp_rx             檢查 MAC / IPv4 / UDP 標頭，邊收邊輸出 payload；幀結束時給 pkt_good / pkt_bad
        │ pay_data, pay_valid, pay_first
        ├──────────────────────────────┐
        │ SW1 = 0：cut-through          ▼ SW1 = 1：store-and-forward
        │                          saf_buffer   整包收完且 CRC 正確才重播
        ▼◄─────────────────────────────┘
   feed_data / feed_valid / feed_first / feed_ts
        │
        ▼
   mold_itch_rx   [2]   最後一個 byte → m_valid
        ▼
   book_core      [3]   m_valid → up_valid（System Event "O" 時改出 up_clear）
        ▼
   bbo_tracker    [4]   up_valid → bbo_valid ───► bbo_hash ───► 七段顯示器（SW0 = 0）
        ▼
   top：變動偵測 + 單一槽合併（pend）+ 延遲計數（lat_min / lat_max → 七段，SW0 = 1）
        ▼
   udp_tx               固定標頭 + 22 bytes 回報 + FCS
        ▼
   下降沿輸出暫存器 ───► ETH_TXEN / ETH_TXD[1:0]

 clk_wiz_0：100 MHz → clk50 ──► 全部邏輯；另經 ODDR 輸出到 ETH_REFCLK 給 PHY
```

方括號內是每一級固定的時脈數（50 MHz，一個時脈 20 ns）。

### 延遲的計算方式

量測的起點是「造成 BBO 改變的那則 ITCH 訊息最後一個 byte 到達」，終點是 TXEN 拉高。設計時的拆解是 mold_itch_rx 2 + book_core 3 + bbo_tracker 4 + top 2 + udp_tx 1；板上計數器（`lat_now = cyc + 1 - pend_t`，在 `pend && tx_ready` 那一拍取樣）量到的最小值是 11 個時脈 = 220 ns，[latency.md](latency.md) 與本文引用的數字都是這個計數器的讀值。

對照 RTL 與 `sim/run.sh sys` 的系統模擬，逐級關係如下：

| 區段 | 時脈數 |
|---|---|
| 最後一個 byte（`feed_valid`）→ `m_valid` | 2 |
| `m_valid` → `up_valid` | 3 |
| `up_valid` → `bbo_valid` | 4 |
| `bbo_valid`（且 `changed`）→ `pend` | 1 |
| `pend` → `udp_tx` 離開 IDLE → `txen` 暫存器拉高 | 2 |

也就是說計數器的「+1」假設 `udp_tx` 接手後下一拍 TXEN 就拉高，但 `udp_tx` 實際上是先進 PRE 狀態、再下一拍才把 `txen` 設為 1，所以 `txen` 暫存器是在第 12 個時脈拉高（上面五段相加），腳位上的 `ETH_TXEN` 再晚半個時脈（下降沿輸出）。計數器讀值比實際少 1 個時脈，屬於量測定義上的誤差，不影響各模式之間的比較。

## 2. 模組說明

### 2.1 `rtl/eth/rmii_rx.v`：RMII 接收

- 100 Mbps RMII 每個 50 MHz 時脈送 2 位元（dibit），LSB 先到；要組回 byte 並找出幀的開頭與結尾。三個狀態 IDLE → PRE → DATA。IDLE 等 `crs_dv` 為 1 且 dibit 為 `01`（前導碼）；PRE 中看到 `11`（SFD 0xD5 的最後一個 dibit）進入 DATA；DATA 中每 4 個 dibit 從左邊推入移位暫存器組成一個 byte，輸出 `data / valid`，第一個 byte 帶 `sof`。
- 幀結束偵測：幀尾 CRS_DV 會以 25 MHz 交替，所以要「連續兩個時脈 CRS_DV = 0」才算結束，輸出 `eof`。

### 2.2 `rtl/eth/udp_rx.v`：標頭檢查與 cut-through 輸出

- CRC32：反射多項式 0xEDB88320、初值 FFFFFFFF，每個 byte 一拍。資料連同 FCS 一起算，正確的幀殘值必為 `0xDEBB20E3`，所以不需要另外取出 FCS 比對。
- 標頭檢查（byte 編號從 SFD 之後算），逐 byte 比對並累積在 `hdr_ok`：

| byte | 條件 |
|---|---|
| 0–5 | 目的 MAC = `02:00:00:00:00:02` |
| 12–13 | EtherType = 0x0800（IPv4） |
| 14 | 0x45（IPv4、20 bytes 標頭） |
| 20–21 | `(byte20 & 0x3F) == 0` 且 byte21 = 0（不是分段） |
| 23 | 協定 = 17（UDP） |
| 30–33 | 目的 IP = 192.168.1.250 |
| 36–37 | 目的 port = 5000 |
| 38–39 | UDP 長度，payload 長度 = 長度 − 8 |

- cut-through：第 42 個 byte 起，只要標頭檢查通過就立刻輸出 `pay_data / pay_valid / pay_first`，不等 FCS。payload 的結尾由 UDP 長度決定，補 0 與 FCS 不會被當成資料。
- 幀結束時（只針對標頭符合的封包）：長度 ≥ 64 且 CRC 殘值正確 → `pkt_good`，否則 `pkt_bad`；並維護 `good_count / bad_count / total_count`。
- 不檢查來源位址，也不驗證 IP / UDP checksum。

### 2.3 `rtl/eth/saf_buffer.v`：store-and-forward 暫存區

- 問題：提供「整包收完、CRC 正確才處理」的對照模式，用來量 cut-through 省了多少延遲。
- 作法：41 位元 × 2,048 的 BRAM，每格存 `{first, data, ts}`（`ts` 是該 byte 到達時的 `cyc`，重播時一起帶出，延遲才能從「網路到達」算起）。三個指標：`wp` 寫入、`cp` 已確認資料的結尾、`rp` 讀取。
  - `pkt_good`：`cp <= wp`（commit，整包開放讀取）
  - `pkt_bad`：`wp <= cp`（rollback，整包丟棄）
  - 讀取端只要 `rp != cp` 就每個時脈送出 1 byte，比網路（4 個時脈 1 byte）快 4 倍。

### 2.4 `rtl/itch/mold_itch_rx.v`：MoldUDP64 + ITCH 解析

- MoldUDP64 標頭：收 Session（10 bytes）、Sequence Number（8）、Message Count（2）。
  - Session 與上一個封包不同 → 視為新 Session，序號重新開始，不算缺號（開機後第一個封包也走這條路）。
  - Session 相同但 Sequence ≠ `next_seq` → `gap_count + 1`。只計數，不丟棄、不要求重送。
  - 每個封包都把 `next_seq` 更新為 Sequence + Count。
  - Count = 0（心跳）或 0xFFFF（Session 結束）：不解析訊息。
- 訊息區塊：2 bytes 長度 + ITCH 訊息，重複 Count 次。支援的訊息子集：

| 類型 | 長度 | 取出的欄位（訊息內位移） |
|---|---|---|
| A（Add Order） | 36 | order reference 11–18、買賣方 19、股數 20–23、價格 32–35 |
| E（Order Executed） | 31 | order reference 11–18、股數 19–22 |
| X（Order Cancel） | 23 | order reference 11–18、股數 19–22 |
| D（Order Delete） | 19 | order reference 11–18 |
| S（System Event） | 12 | 事件代碼 11（放在 `m_side` 輸出） |

- 長度與類型不符 → `len_err + 1`，該訊息不輸出。訊息最後一個 byte 之後固定 2 個時脈輸出 `m_valid`。

### 2.5 `rtl/book/book_core.v`：order book（3 級 pipeline）

- 三張 BRAM 表，各 1,024 格：
  - 委託單表 `ord_mem`：43 位元 `{side, lvl, shares}`，以 order reference 的低 10 位元為索引。
  - 買、賣價位表 `bid_mem / ask_mem`：48 位元 `{epoch, qty}`，以價位編號為索引。
- 價位編號 = (價格 − BASE) / 100，BASE = 950000（$95.0000），以乘 656 再右移 16 位元取代除法。
- 第 1 級讀委託單表；第 2 級決定這則訊息作用的買賣方、價位與數量（A 用訊息內的值並寫入委託單；E / X 扣訊息中的股數；D 扣該委託單剩餘的全部股數），同時讀價位表；第 3 級算出新的價位數量並寫回，輸出 `up_valid / up_side / up_lvl / up_qty`。
- epoch 版本標籤（一個時脈清空）：逐格清 1,024 格要 1,024 個時脈，而 System Event 之後幾十個時脈內就可能來新的 Add。改成每格帶 16 位元版本號，讀出時版本與目前 `epoch` 不同就當作 0；清空 = `epoch + 1`，只要 1 個時脈，與表的大小無關。`epoch` 初值為 1，BRAM 初值 0 代表「從沒寫過」。
- 委託單表不清：新交易日只會引用新的委託單，Add 會覆蓋舊內容。

### 2.6 `rtl/book/bbo_tracker.v`：最佳買賣價（固定 4 個時脈）

- 問題：每次價位數量改變後，要在固定時間內找出「有量的最高買價位」與「有量的最低賣價位」。
- 作法：買賣各一張 1,024 位元的點陣圖（暫存器），位元為 1 代表該價位有量。兩層優先編碼器：先把 1,024 位元分成 32 組、每組 OR 成 1 位元，找出最高（買）／最低（賣）的非零組；下一級再在那一組的 32 位元中找位置。數量另外存在兩張複製的 BRAM（`bid_q / ask_q`），用找到的價位編號讀出。
- 沒有掛單的一邊，`has_*` = 0 且價位、數量輸出 0。
- 清除：`up_clear` 先打一拍成為 `clr_r`（`max_fanout = 50`，讓 Vivado 自動複製暫存器）再清點陣圖，原因見 6.4。數量複製表不清，因為點陣圖清空後不會被讀到，重新有量時會先被寫入。

### 2.7 `rtl/book/bbo_hash.v`：BBO 雜湊

每次 `bbo_valid`（每則 A / E / X / D 訊息一次，不論 BBO 有沒有變）把 BBO 編成 14 bytes（格式見 3.3），每拍送 1 byte 進 CRC32，共 14 拍。七段顯示器顯示 `~crc`，與 Python 端 `zlib.crc32` 對同一串 bytes 的結果相同，用來一眼確認整段行情處理結果正確。`clear` 時 CRC 回到初值。

### 2.8 `rtl/top.v`：變動偵測、合併、延遲計數

- 變動偵測：比較 86 位元的 `{has_bid, bid_lvl, bid_qty, has_ask, ask_lvl, ask_qty}` 與上次的值。`seq` 每次 `bbo_valid` 都加 1，所以回報中的序號等於「重置後第幾則行情訊息」。
- 單一槽合併（conflation）：只有一個待送槽 `pend` + `pend_bbo / pend_seq / pend_t`。`udp_tx` 忙碌時，新的 BBO 變動直接覆蓋還沒送出的舊值，並把 `conflated` 加 1；`pend && tx_ready` 時交給 `udp_tx`。
- 價格換算（`BASE + lvl × 100`）與 XOR 檢查碼在送出前才由 `pend_bbo` 組合算出，不在變動偵測的路徑上。
- 延遲計數：`cyc` 是 32 位元自由計數器。每個 byte 進 `mold_itch_rx` 時帶著時間戳 `feed_ts`（cut-through 為當下的 `cyc`，store-and-forward 為該 byte 從網路到達時存進 BRAM 的 `cyc`，因此包含暫存等待），延後 2 拍對齊 `m_valid` 成為 `t_msg`；BBO 變動時記到 `pend_t`（被合併時更新為較新的那則）；`udp_tx` 接手時更新 16 位元的 `lat_min / lat_max`。
- PHY 重置：`locked` 之後再數 2^20 個時脈（約 21 ms）才放開 `ETH_RSTN`。

### 2.9 `rtl/eth/udp_tx.v`：UDP 傳送

- 回報長度與位址都固定，所以 42 bytes 標頭（乙太網路 14 + IPv4 20 + UDP 8）整個是常數。IPv4 標頭檢查碼用 constant function 在合成時算好，不佔執行期邏輯；UDP checksum 填 0（不檢查）。
- 狀態機 IDLE → PRE（7 × 0x55 + 0xD5）→ BODY（64 bytes，邊送邊算 CRC32）→ FCS（4 bytes，反相後低位 byte 先送）→ GAP（幀間距 12 bytes = 48 個時脈）。`s_ready` 只在 IDLE 為 1。
- 一次傳送佔用線路 8 + 64 + 4 + 12 = 88 bytes = 352 個時脈（7.04 μs），這段時間內新的 BBO 變動只能排隊或被合併。
- 下降沿輸出暫存器：`udp_tx` 在上升沿產生 `txen / txd`，`top.v` 再用 `negedge clk50` 的暫存器送到腳位。PHY 在 REFCLK 上升沿取樣，資料在兩個上升沿正中間變化，前後各約 10 ns，避免 hold 違規。

## 3. 資料格式

全部大端序。

### 3.1 MoldUDP64（PC → FPGA，UDP 目的 port 5000 的 payload）

| 位移 | 長度 | 欄位 |
|---|---|---|
| 0 | 10 | Session |
| 10 | 8 | Sequence Number（本封包第一則訊息的序號） |
| 18 | 2 | Message Count |
| 20 | 2 | 第 1 則訊息的長度 |
| 22 | n | 第 1 則 ITCH 訊息 |
| … | … | 長度 + 訊息，重複 Count 次 |

### 3.2 BBO 回報（FPGA → PC，UDP 5000 → 6000）

整個幀 64 bytes + FCS，位移從目的 MAC 起算。

| 幀內位移 | payload 位移 | 長度 | 內容 |
|---|---|---|---|
| 0–5 | | 6 | 目的 MAC（`top.v` 的 `PC_MAC`） |
| 6–11 | | 6 | 來源 MAC `02:00:00:00:00:02` |
| 12–13 | | 2 | 0x0800 |
| 14–33 | | 20 | IPv4：`45 00`、總長 50、ID 0、`40 00`（DF）、TTL 64、協定 17、checksum、來源 192.168.1.250、目的（`PC_IP`） |
| 34–41 | | 8 | UDP：來源 port 5000、目的 port 6000、長度 30、checksum 0 |
| 42 | 0 | 1 | `0x5B` |
| 43–46 | 1–4 | 4 | seq（u32，重置後第幾則行情訊息，從 1 起） |
| 47–50 | 5–8 | 4 | bid_px = BASE + 價位 × 100；沒有買單時為 0 |
| 51–54 | 9–12 | 4 | bid_qty |
| 55–58 | 13–16 | 4 | ask_px；沒有賣單時為 0 |
| 59–62 | 17–20 | 4 | ask_qty |
| 63 | 21 | 1 | payload 位移 1–20 這 20 bytes 的 XOR |

價格單位是 $0.0001。payload 與階段 C UART 版的 22 bytes BBO 回報格式相同。

### 3.3 BBO 雜湊紀錄（14 bytes，只在 FPGA 內部與 Python 參考模型使用）

| 位移 | 長度 | 欄位 |
|---|---|---|
| 0 | 1 | has_bid（0 / 1） |
| 1 | 2 | bid_lvl（10 位元價位編號） |
| 3 | 4 | bid_qty |
| 7 | 1 | has_ask |
| 8 | 2 | ask_lvl |
| 10 | 4 | ask_qty（Python 端整筆為 `struct.pack(">BHIBHI", ...)`） |

## 4. 重置語意（System Event "O"）

收到 `S` 訊息且事件代碼為 `O`（Start of Messages）時：

- `book_core`：`epoch + 1`，並在 3 拍後輸出 `up_clear`（與 `up_valid` 相同的時序）。
- `bbo_tracker` 清點陣圖；`bbo_hash` 回到初值。
- `top.v`：`seq`、`last_bbo`、`lat_min / lat_max` 歸零，所以每次 `verify_eth.py` 的雜湊與延遲統計都是獨立的。
- `S` 訊息本身不產生 `up_valid / bbo_valid`，不佔 BBO 序號。
- 不會被清除（只有重新燒錄才歸零）：`tx_count`、`conflated`、`msg_count`、`gap_count`、`s_seen`、`clr_seen`。

搭配 MoldUDP64 的 Session 判斷（2.4），PC 每次測試換一個新的 Session、先送一則 `S` + `O`，就能不重新燒錄連續測試。

## 5. 開關與顯示

| 元件 | 意義 |
|---|---|
| SW0 = 0 | 七段顯示 BBO 雜湊（8 位十六進位，`~crc`） |
| SW0 = 1 | 七段左 4 位 = `lat_min`、右 4 位 = `lat_max`（時脈數，十六進位）。剛燒錄、還沒送封包時是 `FFFF 0000` |
| SW1 = 0 | cut-through：邊收邊處理 |
| SW1 = 1 | store-and-forward：整包收完、CRC 正確才處理。只能在兩次測試之間切換，不能在封包中途撥 |
| LED15–8 | `tx_count[7:0]`：送出的回報封包數（低 8 位） |
| LED7–4 | `clr_seen`：`up_clear` 觸發次數 |
| LED3–0 | `s_seen`：收到的 S 訊息數 |

兩個開關各經過兩級同步器。小數點 DP 恆滅。

## 6. 工程取捨

### 6.1 cut-through 的風險

cut-through 在 FCS 驗完之前就已經更新 order book，CRC 錯誤時動作無法撤回。store-and-forward 絕對安全，但每則訊息都要多等整個封包剩下的 byte、FCS、CRC 判斷與重播，而且重播時 BBO 變動擠在一起，被合併的回報變多（實測數字見 [latency.md](latency.md)）。本設計預設採 cut-through：正常線路上位元錯誤極少，以很小的風險換取數倍的延遲差距。萬一發生，實務上的復原方式是由序號缺口偵測、再向交易所要求重送；本專案只做到計數（`bad_count`、`gap_count`），沒有實作重送。

### 6.2 為什麼合併回報

一個回報封包佔線路 352 個時脈，而行情可以每 4 個時脈進來 1 byte、BBO 變動可能比送得出去的速度快。若用佇列，忙碌時送出的會是越來越舊的 BBO；單一槽覆蓋保證送出的永遠是最新狀態。回報帶有序號，PC 仍可逐筆驗證收到的每一筆（只要求序號遞增），被合併掉幾筆也算得出來。

### 6.3 單一時脈、沒有 CDC

RMII 規定 50 MHz 參考時脈，PHY 沒有自己的時脈，由 FPGA 經 ODDR 提供。接收、解析、order book、傳送全部跑在同一個 `clk50`，模組之間不需要非同步 FIFO 或握手，延遲可以直接用時脈數計算。要讓核心邏輯跑得更快就得另開時脈域並加非同步 FIFO，而延遲的大宗在網路傳輸而不是運算，所以沒有這樣做。

### 6.4 兩次時序優化

都沒有增加 pipeline 級數，延遲維持不變。

| 步驟 | 當時的關鍵路徑 | 全週期最差 slack | 估計 Fmax |
|---|---|---|---|
| 優化前 | `bbo_tracker` 輸出 → 乘 100 加 BASE → 比較 → `pend_t` 的 CE（7 層邏輯） | 7.004 ns | 約 77 MHz |
| 1. 變動偵測改比較價位編號 | `up_clear` → 點陣圖 2,048 個暫存器的重置（0 層邏輯、扇出 2,243、繞線 10.3 ns） | 8.480 ns | 約 87 MHz |
| 2. 清除訊號打一拍並限制扇出 | `book_core` 的價位位址 → 點陣圖 | 9.538 ns | 約 96 MHz |

1. 價位相同價格就相同，而且沒有掛單時價位與數量都輸出 0，所以直接比較 `{有無, 價位, 數量}` 與比較 `{價格, 數量}` 等價；乘加移到送出前的非關鍵路徑。
2. `clr_r` 加 `max_fanout = 50`，讓工具複製暫存器、各自放在負載旁邊。代價是點陣圖晚 1 個時脈清除；System Event 之後下一則訊息最快約 84 個時脈後才到點陣圖，不影響功能。

第二步之後 Design Runs 顯示的 WNS 是 8.839 ns，那是 `txen / txd` 上升沿到下降沿輸出暫存器的半週期路徑（需求 10 ns、實際不到 1 ns），不是瓶頸，不能拿來算 Fmax。

原則：先想有沒有運算其實不必在這條路徑上做，再考慮切 pipeline；慢的路徑即使不在行情到回報的主路徑上，也一樣限制整個時脈；看 timing report 時要先辨認出半週期路徑。系統時脈始終是 50 MHz，這裡提升的只是餘裕。

### 6.5 討論過但沒有做

- 標頭提前送出：運算的同時先送前導碼與固定標頭（TXEN 拉高後要 200 個時脈才送到第一個 payload 位元）。
- 對 `up_lvl` 限制扇出，或把點陣圖拆小；把核心邏輯移到更快的時脈域。
- 是否另外做一份不含 ILA 的版本，尚未決定。

## 7. 已知限制

- 只處理單一商品：不看 Stock Locate，也不比對股票代碼。
- 價位表 1,024 格：$95.0000 起、每檔 $0.01；超出範圍的價格沒有檢查。
- 委託單表以 order reference 低 10 位元為索引，沒有處理碰撞。
- `epoch` 為 16 位元，重置 65,536 次後會繞回。
- 不回應 ARP（PC 端必須設定靜態 ARP，見 [setup.md](setup.md)）；不驗證 IP / UDP checksum，不檢查來源位址；送出的 UDP checksum 為 0。
- 序號缺口只計數，不發重送要求；`gap_count`、`bad_count`、`len_err`、`conflated` 目前沒有接到 LED，只能在模擬或 ILA 中觀察。
- PC 的 MAC 與 IP 寫死在 `rtl/top.v`（`PC_MAC`、`PC_IP`），換電腦要改碼重新合成。
- `top.v` 仍例化 `ila_0` 與除錯用的 LED 計數器，合成時需要該 IP。
- 延遲計數器的讀值比 `txen` 暫存器實際拉高的時間少 1 個時脈（見第 1 節）。XDC 沒有 I/O delay 約束。
