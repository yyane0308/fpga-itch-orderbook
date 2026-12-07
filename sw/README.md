# 電腦端的程式

## `python/`：參考模型、測資產生、上板驗證

所有階段的腳本放在同一個資料夾，彼此直接 `import`（例如 `from itch_feed import ...`），不需要安裝成套件。測資（`.mem`）寫到執行時的工作目錄。

需要的套件：UART 的腳本要 `pyserial`；其餘只用標準函式庫。

| 階段 | 腳本 | 用途 |
|---|---|---|
| 基礎 | `uart_test.py` | 送一串字到 UART 回音機，檢查回來的內容 |
| 基礎 | `fifo_test.py` | 連續送 1,000 個字元，檢查非同步 FIFO 專案回傳的 2,000 個字元 |
| A | `market_feed.py` | Mini-MDP3 編碼、參考解碼、tick 產生器（其他階段 A／B 腳本都會 import） |
| A | `make_stim.py` | 產生 `tb_parser` 的測資：正常封包、壞封包、雜訊、序號跳號 |
| A | `live_feed.py` | 每 0.1 秒送一筆 tick，看七段顯示器跟著跳 |
| A | `verify_feed.py` | 上板驗證：送 300 筆，逐筆比對 FPGA 回報 |
| B | `make_sma_stim.py` | 產生 `tb_sma`／`tb_ema`／`tb_vwap` 的測資與參考答案 |
| B | `strategy_ref.py` | 策略的參考模型（EMA 交叉 + VWAP 濾網） |
| B | `make_strategy_stim.py` | 產生 `tb_strategy` 的測資與預期下單 |
| B | `verify_strategy.py` | 上板驗證：送 1,000 筆 tick，比對下單訊息與延遲 |
| C–E | `itch_feed.py` | ITCH 5.0 編解碼、市場模擬器、參考 order book（階段 C 之後的腳本都會 import） |
| C | `make_itch_stim.py` | 產生 `tb_itch` 的測資 |
| C | `make_book_stim.py` | 產生 `tb_book`／`tb_bbo` 的測資、每則訊息後的 BBO、最終整本 book |
| C | `scan_analysis.py` | 統計最佳價位被清空時，線性搜尋要走幾格 |
| C | `verify_book.py` | 上板驗證（UART）：送 2,000 則 ITCH，比對 BBO 回報 |
| D | `make_eth_stim.py` | 產生 `tb_eth` 的 RMII 波形（含壞 CRC、幀尾 CRS_DV 交替） |
| D | `make_udp_stim.py` | 產生 `tb_udp` 的測資（不同 MAC／IP／port、壞 CRC、短封包） |
| D | `make_mold_stim.py` | 產生 `tb_mold`／`tb_system` 的測資（MoldUDP64 封包、心跳、別的 port） |
| D | `send_udp.py` | 送隨機 UDP 封包，印出 payload 的 CRC32 跟七段顯示器對 |
| D | `send_mold.py` | 送 20,000 則 ITCH（固定 Session，不送重置） |
| D | `send_reset.py` | 只送一個 System Event `O`，測試重置 |
| D–E | `verify_eth.py` | 上板驗證（乙太網路）：重置 → 送 20,000 則 → 逐筆比對 UDP 回報 → 印出雜湊。`python verify_eth.py <IP>` 可以把目標改成別台機器（例如跑 `udp_book` 的 Linux） |

UART 腳本裡的序列埠寫死成 `COM3`、115200 baud；乙太網路腳本的 FPGA 位址是 `192.168.1.250:5000`，回報收在 UDP 6000。換環境時改腳本開頭的常數。

在 Linux 上不接板子也能跑的部分：

```bash
python sw/python/itch_feed.py        # 市場模擬器自我測試，印出訊息統計與最後的 book
python sw/python/scan_analysis.py    # 線性搜尋距離統計
sim/run.sh                           # 產生全部測資並跑完所有 testbench
```

## `c/`：軟體對照組

跟 FPGA 用相同資料結構的 C 版 order book，用來比較延遲。結果在 [docs/latency.md](../docs/latency.md)。

```bash
cd sw/c
python dump_itch.py 200000                              # 產生 itch_msgs.bin，印出預期的 BBO 雜湊
gcc -O2 -march=native -o book_bench book_bench.c
./book_bench                                            # 每則訊息的處理時間分布，雜湊要跟上一行相同

gcc -O2 -march=native -o udp_book udp_book.c
./udp_book                                              # 阻塞模式，聽 UDP 5000
./udp_book -p                                           # 忙輪詢模式
# 另一台電腦：python verify_eth.py <這台的 IP>；閒置約 2 秒後 udp_book 會印出延遲統計
```

`book_bench.c` 用 `rdtsc` 量時間，只能在 x86-64 上編譯；`udp_book.c` 用到 Linux 的 `SO_TIMESTAMPING`。
