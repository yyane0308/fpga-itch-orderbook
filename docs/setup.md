# 環境與重現步驟

設計本身的說明見 [design.md](design.md)，量測結果見 [latency.md](latency.md)。

## 1. 工具版本

| 用途 | 工具 | 在哪裡跑 |
|---|---|---|
| 合成、實作、燒錄、ILA | Vivado 2025.2.1（Standard Edition，只裝 7 Series） | Windows PC |
| 送行情、驗證回報 | Python（只用標準函式庫）、Wireshark + Npcap | Windows PC |
| 不需要 Vivado 的模擬 | Icarus Verilog 12.0、Python | Linux server |
| 階段 C 的 cocotb 測試 | cocotb 2.1.0（conda 環境 `fpga`） | Linux server |
| 軟體對照組 | gcc | Linux server |

板子：Nexys A7-100T，板上 PHY 為 LAN8720A（10/100、RMII）。

## 2. 建立 Vivado 專案

`scripts/build.tcl` 會重建整個專案（加入 `rtl/` 與 `constraints/nexys_a7_eth.xdc`）並產生下面兩個 IP，repo 裡不放 Vivado 專案資料夾。一般的執行方式是：

```
vivado -mode batch -source scripts/build.tcl
```

細節以腳本開頭的說明為準。若要在 GUI 手動建立，IP 設定如下，名稱必須一致，因為 `rtl/top.v` 直接以這兩個名稱例化。

### 2.1 Clocking Wizard：`clk_wiz_0`

| 項目 | 設定 |
|---|---|
| 輸入 `clk_in1` | 100 MHz（板上 CLK100MHZ，E3） |
| 輸出 | 只開 `clk_out1` = 50.000 MHz |
| reset | 取消 |
| locked | 保留（其餘預設） |

XDC 裡沒有 `create_clock`，時脈約束由這個 IP 帶入。

### 2.2 ILA：`ila_0`

Monitor Type = Native、Number of Probes = 10、Sample Data Depth = 1024，其餘預設；時脈接 `clk50`。

| Probe | 寬度 | 訊號 | 意義 |
|---|---|---|---|
| probe0 | 1 | `feed_valid` | 送進 `mold_itch_rx` 的 byte |
| probe1 | 1 | `m_valid` | 解析出一則 ITCH 訊息 |
| probe2 | 8 | `m_type` | 訊息類型 |
| probe3 | 1 | `up_valid` | order book 更新完成 |
| probe4 | 1 | `bbo_valid` | BBO 算好 |
| probe5 | 1 | `changed` | BBO 與上次不同 |
| probe6 | 1 | `pend` | 有一筆 BBO 等著送 |
| probe7 | 1 | `tx_ready` | `udp_tx` 空閒 |
| probe8 | 1 | `txen` | 開始送封包 |
| probe9 | 16 | `lat_now[15:0]` | 延遲（時脈數） |

觸發條件在 Hardware Manager 執行期設定，不在 IP 裡：`pend == 1` AND `tx_ready == 1`（Radix [B]），Trigger position in window = 512。按 Run Trigger 之後再跑 `verify_eth.py`。觸發點以外的 `lat_now` 是 16 位元繞回的值，沒有意義。想抓最壞情況可以再加 `lat_now > 300`（Radix [U]）。燒錄時要一併載入 Debug probes file（`.ltx`），Vivado 會自動帶入。

### 2.3 腳位（`constraints/nexys_a7_eth.xdc`，全部 LVCMOS33）

| 訊號 | 腳位 | 訊號 | 腳位 |
|---|---|---|---|
| CLK100MHZ | E3 | ETH_TXEN | B9 |
| ETH_REFCLK | D5 | ETH_TXD[0] | A10 |
| ETH_RSTN | B3 | ETH_TXD[1] | A8 |
| ETH_CRSDV | D9 | SW0 | J15 |
| ETH_RXD[0] | C11 | SW1 | L16 |
| ETH_RXD[1] | D10 | DP | H15 |

七段顯示器與 16 顆 LED 的腳位見 XDC。沒有使用 ETH_MDC / MDIO / RXERR / INTN，PHY 靠預設的自動協商運作。

## 3. 網路設定

實際使用的接法：板子的網路孔接到 PC 所在區域網路的同一台交換器（路由器的 LAN 埠），PC 本身的網路設定完全不用改。

| 項目 | 值 | 定義位置 |
|---|---|---|
| FPGA MAC | `02:00:00:00:00:02`（locally administered） | `udp_rx.v` / `udp_tx.v` 參數預設值 |
| FPGA IP | 192.168.1.250（要選 DHCP 配發範圍以外、沒人用的位址） | 同上 |
| FPGA 接收 | UDP port 5000 | `udp_rx.v` 的 `MY_PORT` |
| 回報 | 來源 port 5000 → PC 的 UDP port 6000 | `udp_tx.v` |
| PC IP / MAC | 192.168.1.111 / `00:11:22:33:44:55` | `rtl/top.v` 的 `PC_IP`、`PC_MAC` |

換一台 PC 或換網段時，要改 `rtl/top.v` 的 `PC_IP`、`PC_MAC`（必要時連同 FPGA 的 IP），重新合成。FPGA 在還沒送過封包之前，交換器不知道它的 MAC 在哪個埠，會把封包廣播到所有埠，板子仍然收得到。

PHY 沒有自己的時脈，完全靠 FPGA 輸出的 50 MHz。板子還沒燒錄時，板子與交換器兩端的 link 燈都不會亮，這是正常現象。

## 4. Windows PC 端

### 4.1 靜態 ARP

FPGA 不回應 ARP，PC 必須手動登記。用「系統管理員」身分開 PowerShell（一般權限會出現存取被拒）：

```powershell
Get-NetAdapter        # 確認介面名稱，下面以「乙太網路」為例
Remove-NetNeighbor -InterfaceAlias "乙太網路" -IPAddress 192.168.1.250 -Confirm:$false
New-NetNeighbor -InterfaceAlias "乙太網路" -IPAddress 192.168.1.250 -LinkLayerAddress "02-00-00-00-00-02" -State Permanent
Get-NetNeighbor -IPAddress 192.168.1.250     # 應為 02-00-00-00-00-02 / Permanent
```

- 先 `Remove` 是因為之前若 ping 過這個位址，會留下一筆 Unreachable 的暫時紀錄，直接新增會報「已存在」。
- 這筆紀錄存在 ActiveStore，重開機後消失，要重新設定。

### 4.2 防火牆

讓 FPGA 的回報進得來（系統管理員 PowerShell，做一次即可）：

```powershell
New-NetFirewallRule -DisplayName "FPGA UDP 6000" -Direction Inbound -Protocol UDP -LocalPort 6000 -Action Allow
```

### 4.3 Wireshark

抓有線網路那個介面。

- `eth.src == 02:00:00:00:00:02`：FPGA 送出的回報（192.168.1.250 → PC、5000 → 6000、64 bytes）。
- `udp.dstport == 5000`：PC 送給 FPGA 的 MoldUDP64 封包（例如確認 System Event 的內容）。

判斷方式：Wireshark 看得到回報但 Python 收不到，是防火牆；Wireshark 也看不到，是 FPGA 傳送端的問題。

### 4.4 執行驗證

把 `sw/python/` 整個資料夾複製到 PC（`verify_eth.py` 會 import 同資料夾的 `itch_feed.py`），在該資料夾執行：

```
python verify_eth.py                 # 送到 FPGA（預設 192.168.1.250）
python verify_eth.py <目標 IP>       # 送到別台，例如跑軟體對照組 udp_book 的 Linux server
```

腳本的動作：

1. 以目前時間為亂數種子，產生新的 Session 名稱。
2. 先送一則 System Event "O"，讓 FPGA 清空 order book、序號與雜湊，所以可以連續執行，不用重新燒錄。
3. 以每秒 2,000 個封包送出 20,000 則 ITCH 訊息，每個封包 1–8 則。速度用 `perf_counter` 忙等待控制，因為 Windows 的 `time.sleep(0.001)` 實際上會睡約 15 ms。
4. 同時在 UDP 6000 接收回報，結束後用 Python 參考模型逐筆比對。

`PASS` 代表：收到的每一筆回報都通過格式與 XOR 檢查、序號嚴格遞增、內容與參考模型在該序號當下的 BBO 完全相同（`mismatches: 0`），而且最後一筆回報等於最終的 BBO。回報數少於 BBO 變動次數是正常的，差額就是被合併的筆數。

另外要用眼睛核對：SW0 = 0 時，七段顯示器應與腳本最後印出的 `7-segment should show:` 相同；SW0 = 1 時顯示本次的最小／最大延遲。

其他腳本：`send_reset.py` 只送一則 System Event "O"；`send_mold.py`、`send_udp.py` 是較早里程碑用的單向測試。

### 4.5 上板前後的檢查清單

這幾項都是實際踩過的問題（經過見 [里程碑紀錄](../stages/d_ethernet_milestones/README.md)）：

1. Program 之前，看 Design Runs 的 Start 時間是不是這一次的。原始碼改了但 runs 沒有重跑時，不一定會顯示 Out-of-date。
2. Program 之後，LED7–0（S 訊息數、重置次數）應該歸零。如果計數器接著上一輪繼續數，代表新的 bitstream 沒有燒進去。
3. `top.v` 新增了輸入埠（例如 SW0、SW1）時，確認 XDC 也換成對應的版本。
4. Generate Bitstream 沒有反應、runs 停在 Scripts Generated 時，檢查 `ila_0`、`clk_wiz_0` 是否已經產生。
5. 先 Program 再跑 Python；SW1 只在兩次測試之間切換。

## 5. Linux server 端

### 5.1 模擬（Icarus Verilog）

```
conda activate fpga
sim/run.sh              # 全部測試
sim/run.sh eth sys      # 只跑名稱含有這些字的測試
```

流程是 Python 參考模型產生測資（`.mem`）→ `iverilog` 編譯 → `vvp` 執行 → 檢查 testbench 是否印出 PASS，產物都在 `sim/build/`。乙太網路系統相關的測試有 `eth_frame`（`rmii_rx` + CRC32）、`eth_udp_rx`（`udp_rx`）、`eth_mold`（接收到 BBO 雜湊整條路徑）、`eth_udp_tx`（`udp_tx` 接回接收端的 loopback），以及整個 `top.v` 的 `sys_cut_through`（SW1 = 0）與 `sys_store_fwd`（SW1 = 1）。

- testbench 裡的測資路徑寫死為 Windows 上的 `C:/fpga/`（給 Vivado 模擬器用）；`run.sh` 編譯前會把這段路徑拿掉，改讀 `sim/build/`，repo 裡的檔案不會被改動。
- 要在 Vivado 模擬器裡跑同一批 testbench 時，先在該資料夾執行對應的 `make_*_stim.py` 產生 `.mem`，或把 testbench 裡的路徑改成自己的位置。
- `sim/support/xilinx_stubs.v` 是 `clk_wiz_0`、`ila_0`、`ODDR` 的模擬替身，只給 Icarus 用，不要加進 Vivado 專案。
- 可用環境變數 `PYTHON` 指定直譯器（預設 `python3`）。

### 5.2 軟體對照組（`sw/c/`）

```
conda activate fpga
cd sw/c
python dump_itch.py 200000                              # 產生 itch_msgs.bin 與參考雜湊
gcc -O2 -march=native -o book_bench book_bench.c && ./book_bench
gcc -O2 -march=native -o udp_book udp_book.c
./udp_book          # 阻塞模式
./udp_book -p       # 忙輪詢模式
```

`udp_book` 聽 UDP 5000，把 22 bytes 回報送回發送端的 port 6000；在 Windows PC 上以 `python verify_eth.py <Linux server 的 IP>` 對它送行情。若 `sudo ufw status` 顯示 active，需要先 `sudo ufw allow 5000/udp`。量測方法與結果見 [latency.md](latency.md)。
