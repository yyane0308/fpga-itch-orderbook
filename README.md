# FPGA 行情處理：從點亮 LED 到乙太網路 ITCH order book

[![sim](https://github.com/yyane0308/fpga-itch-orderbook/actions/workflows/sim.yml/badge.svg)](https://github.com/yyane0308/fpga-itch-orderbook/actions/workflows/sim.yml)

> **English summary.** A learning project on a Digilent Nexys A7-100T (Artix-7), written in Verilog: MoldUDP64 / ITCH 5.0 market data comes in over 100 Mbps Ethernet, the FPGA maintains an order book and sends a UDP report whenever the best bid/offer changes. Last byte in to TXEN out is a fixed 12 clock cycles at 50 MHz (240 ns); the same book in C over Linux sockets has a 3.83 μs median with busy polling. Every module is checked against a Python reference model (`sim/run.sh` runs all testbenches under Icarus Verilog). Code comments are in Traditional Chinese; the design notes and latency measurements are also available in English ([design](docs/design.en.md), [latency](docs/latency.en.md)).

在 Digilent Nexys A7-100T（Artix-7）上，用 Verilog 從零做出一條完整的行情處理路徑：

**電腦用 UDP 送 Nasdaq 格式的行情（MoldUDP64 + ITCH 5.0）→ FPGA 解析、維護 order book、找出最佳買賣價 → 最佳價一變動就用 UDP 回報。**

訊息最後一個 byte 從網路線進來，到回報封包開始送出，固定 **12 個時脈（240 ns @ 50 MHz）**。同樣的 order book 用 C 寫、在 Linux 上用一般 socket 忙輪詢，中位數是 3.83 μs。

這是一個學習專案：100 Mbps、單一商品、1,024 個價位，用來學架構與量測方法，不是能上線交易的系統。學習計畫見 [docs/learning-plan.md](docs/learning-plan.md)。

## 系統

```mermaid
flowchart LR
    PC1["PC<br/>MoldUDP64 + ITCH 5.0"] -->|"UDP / 100 Mbps RMII"| RX["rmii_rx<br/>dibit → byte"]
    RX --> UDP["udp_rx<br/>標頭檢查、CRC32"]
    UDP -->|"cut-through"| MOLD["mold_itch_rx<br/>2 個時脈"]
    UDP -.-> SAF["saf_buffer<br/>store-and-forward（SW1）"]
    SAF -.-> MOLD
    MOLD --> BOOK["book_core<br/>3 個時脈"]
    BOOK --> BBO["bbo_tracker<br/>4 個時脈"]
    BBO --> TOP["top：變動偵測、合併<br/>1 個時脈"]
    BBO --> HASH["bbo_hash → 七段顯示器"]
    TOP --> TX["udp_tx<br/>2 個時脈"]
    TX -->|"UDP"| PC2["PC<br/>BBO 回報"]
```

整個設計跑在同一個 50 MHz 時脈（RMII 的參考時脈），PHY 是板上的 LAN8720A。

| 模組 | 做什麼 |
|---|---|
| [`rtl/eth/rmii_rx.v`](rtl/eth/rmii_rx.v) | RMII 的 2-bit 資料組成 byte，偵測前導碼、SFD 與幀結束 |
| [`rtl/eth/udp_rx.v`](rtl/eth/udp_rx.v) | 檢查 Ethernet／IPv4／UDP 標頭與 CRC32；標頭通過後 payload 邊收邊往下送（cut-through） |
| [`rtl/eth/saf_buffer.v`](rtl/eth/saf_buffer.v) | store-and-forward 暫存區：整包收完、CRC 正確才放行，錯誤就整包丟棄 |
| [`rtl/itch/mold_itch_rx.v`](rtl/itch/mold_itch_rx.v) | MoldUDP64 的 Session／序號／訊息數，拆出 ITCH 的 A／E／X／D／S 訊息 |
| [`rtl/book/book_core.v`](rtl/book/book_core.v) | 委託單表 + 買賣價位表（BRAM），3 級 pipeline；每格帶版本標籤，1 個時脈清空整本 book |
| [`rtl/book/bbo_tracker.v`](rtl/book/bbo_tracker.v) | 1,024 位元點陣圖 + 兩層優先編碼器，固定 4 個時脈找出最佳買賣價 |
| [`rtl/book/bbo_hash.v`](rtl/book/bbo_hash.v) | 把每一次的 BBO 串起來算 CRC32，顯示在七段顯示器上跟 Python 對答案 |
| [`rtl/eth/udp_tx.v`](rtl/eth/udp_tx.v) | 組出完整的 Ethernet／IPv4／UDP 封包送出 |
| [`rtl/top.v`](rtl/top.v) | 把上面接起來，加上 BBO 變動偵測、回報合併、延遲計數器與 ILA |

設計細節、封包格式與取捨：[docs/design.md](docs/design.md)（[English](docs/design.en.md)）。

## 量到的數字

| | 結果 |
|---|---|
| tick-to-trade（最後一個 byte → TXEN） | 12 個時脈 = 240 ns；回報要排隊時最多再等一個封包的時間（約 7 μs） |
| cut-through vs store-and-forward（板上計數器） | 最小 11 vs 71 個時脈；最大 362 vs 1,160 個時脈 |
| 時序（50 MHz，週期 20 ns） | 全週期最差餘裕 7.0 → 9.5 ns，估計 Fmax 約 77 → 96 MHz，沒有多加 pipeline |
| 資源 | 4,470 LUT、6.5 BRAM（不含 ILA） |
| 軟體對照（i7-10700F，Linux socket） | 忙輪詢中位數 3.83 μs、最大 25.7 μs；阻塞模式中位數 33.7 μs、最大 192 μs |
| 純運算（order book + BBO） | FPGA 固定 140 ns；C 版中位數 20 ns，但 p99.9 是 162 ns、最大 26 μs |

每個數字是怎麼量的、要怎麼讀：[docs/latency.md](docs/latency.md)（[English](docs/latency.en.md)）。板上的延遲計數器比實際少算 1 個時脈，所以板上讀到的最小值是 11。

## 怎麼驗證

每一層都拿 Python 參考模型（[`sw/python/itch_feed.py`](sw/python/itch_feed.py) 等）當標準答案。

1. **Verilog testbench**：每個模組都有，測資由 Python 產生。
2. **cocotb 隨機測試**：3 萬則隨機 ITCH 訊息，每則訊息之後的 BBO 逐筆比對，最後把整張價位表讀出來對。
3. **整個 `top.v` 的系統模擬**：餵 RMII 波形，檢查 BBO 雜湊、回報封包數與延遲計數器。
4. **上板**：電腦送 20,000 則訊息，FPGA 回來的每一個 UDP 回報都跟參考模型比對；七段顯示器上的雜湊要跟 Python 算的一樣。
5. **ILA**：在晶片內抓波形，看延遲的每一段。

第 1～3 項不需要 Vivado，也不需要板子：

```bash
# 需要 Icarus Verilog 與 Python 3
sim/run.sh                 # 21 個測試，約半分鐘
sim/run.sh sys             # 只跑名稱含 sys 的（整個系統，cut-through 與 store-and-forward 各一次）

# cocotb（pip install cocotb pytest）
cd stages/c_orderbook_uart/cocotb && python test_book.py
```

## 重建 Vivado 專案

repo 裡只有原始碼，Vivado 專案用腳本重建（Vivado 2025.2.1 Standard，免授權）：

```bash
vivado -mode batch -source scripts/build.tcl                # 建立專案與兩個 IP（clk_wiz_0、ila_0）
vivado -mode batch -source scripts/build.tcl -tclargs bit   # 一路跑到 bitstream
```

`build.tcl` 是依照原本在 GUI 裡的設定寫的，還沒有實際跑過。上板要改的地方（電腦的 IP 與 MAC 寫在 `rtl/top.v` 開頭）、網路與 Windows 的設定、`verify_eth.py` 的用法：[docs/setup.md](docs/setup.md)。

## 目錄

```
rtl/            最終系統的 RTL（上表）
constraints/    Nexys A7 的腳位約束
scripts/        build.tcl：重建 Vivado 專案
sim/            testbench、模擬用替身模組、run.sh
sw/python/      參考模型、測資產生、上板驗證腳本（所有階段）
sw/c/           軟體對照組：book_bench、udp_book
docs/           設計說明、延遲量測、環境設定、學習計畫
stages/         走到最終系統之前的每一步
```

## 一路走過來的階段

| 階段 | 內容 | 交付 |
|---|---|---|
| [基礎](stages/basics/) | LED、加法器、debounce、七段顯示器、狀態機、UART、MMCM、非同步 FIFO | 9 個小專案 |
| [A：UART 行情接收](stages/a_uart_feed/) | 仿 CME MDP 3.0 的 53 bytes 成交訊息，解析後顯示成交價並回報 | 300 筆端對端比對 |
| [B：串流計算](stages/b_stream_calc/) | SMA、EMA（位移代替乘除）、VWAP 比較（不做除法）、均線交叉策略 | tick 到下單訊息固定 7 個時脈 |
| [C：order book](stages/c_orderbook_uart/) | ITCH 5.0 解析、BRAM order book、點陣圖找最佳價；cocotb 隨機驗證 | 解析完成到 BBO 固定 7 個時脈 |
| [D／E：乙太網路與延遲](stages/d_ethernet_milestones/) | RMII、UDP 收發、MoldUDP64、重置、延遲計數器、ILA、store-and-forward、時序優化 | 上面的最終系統；每一步的 `top.v` 都留著 |

## 已知限制

- 單一商品、1,024 個價位（$95.00 起、每檔 $0.01）；委託單表直接用委託單編號的最低 10 位元當位址，靠行情產生器保證不碰撞。真實行情需要雜湊表或 CAM。
- 100 Mbps、訊息之間至少隔 3 個時脈，所以 order book 沒有做資料轉發；10G 線路上訊息背靠背時就需要。
- FPGA 不回 ARP（電腦要設靜態 ARP）、不驗 IP／UDP checksum；序號跳號只計數，不要求重送。
- cut-through 模式下 CRC 錯誤的封包已經進了 order book，不會回滾。
- 電腦的 IP 與 MAC 是 `top.v` 裡的常數；`top.v` 仍然接著 ILA。
- 延遲計數器的讀值比 TXEN 實際拉高少 1 個時脈。

## 關於這個 repo

2026 年 9 月底到 10 月初一步一步做出來的，當時的檔案分散在幾個 Vivado 專案和一台 Linux 伺服器上；這個 repo 是做完之後整理的，整理時把所有 testbench 用 `sim/run.sh` 重新跑過一遍。

## 授權

[MIT](LICENSE)
