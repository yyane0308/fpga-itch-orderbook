# FPGA 高頻交易學習計畫（Nexys A7-100T）

> 2026-09-30 擬定，勾選狀態為 2026-12-07 的進度。

約 15 週從點亮 LED 走到用 FPGA 解析 UDP 行情並回傳下單，每個階段都有可上板驗證的交付成果。

**原則**：每個模組先寫 testbench 再上板；每個 HFT 階段都有 Python 參考模型對答案；延遲一律以 clock cycle 記錄。

## 第 0 步：環境安裝

建議裝 Vivado 2025.2.1（舊的免費 Standard Edition），不要裝 2026.1。Standard Edition 不需要授權檔，完整支援 Artix-7 100T；2026.1 改成分級授權，免費的 BASIC 版每年要重新申請授權，且僅支援 5 個 ILA 除錯探針，階段 E 會不夠用。

- [x] 在 AMD 官網建立帳號（基本資料要填完整，否則會卡在出口管制檢查）
- [x] 到 2025.2 下載頁下載 Windows Self Extracting Web Installer（2025.2.1）
- [x] 安裝時選 Vivado → Vivado ML Standard，裝置只勾 7 Series，保留 cable drivers
- [x] 安裝路徑用純英文、無空格（預設 `C:\AMDDesignTools` 即可）
- [x] 安裝 Digilent board files（GitHub：Digilent/vivado-boards）
- [x] 下載 Nexys A7-100T master XDC（GitHub：Digilent/digilent-xdc）
- [x] 第一個專案：開關控制 LED，跑完合成 → 實作 → bitstream → 燒錄
- [x] 第二個專案：100 MHz 分頻讓 LED 閃爍

模擬與驗證工具（階段 C 前裝好即可）：Python、cocotb、Icarus Verilog 或 Verilator、GTKWave。

## 基礎階段（第 1–4 週）

目標是能獨立寫出有 testbench、過 timing 的循序電路，這是 HFT 路線的前提。

### 第 1–2 週：組合與循序邏輯

- [x] 加法器、多工器、解碼器，結果顯示在 LED
- [x] 計數器與按鈕 debounce
- [x] 七段顯示器掃描（8 位數多工）
- [x] 有限狀態機：紅綠燈或密碼鎖
- [x] 每個模組都寫 testbench，先模擬再上板

### 第 3–4 週：介面與時序

- [x] UART 收發，與電腦 serial terminal 互傳
- [ ] VGA 輸出：色條畫面 → 會動的方塊或 Pong（手邊沒有螢幕，跳過）
- [x] Clocking Wizard（MMCM）產生多個時脈
- [x] BRAM、FIFO IP 與跨時脈域（CDC）
- [x] 看懂 timing report：WNS、setup/hold slack

## HFT 階段 A–E（第 5 週起）

整體流程是 PC 產生行情 → FPGA 接收與解析 → 即時計算 → 回傳訊號，每個階段都用 Python 參考模型對答案。

### 階段 A：UART 行情接收（2 週）

- [x] 定義二進位 tick 格式：參考 CME MDP 3.0（SBE 編碼、小端序）的 53 bytes Mini-MDP3 成交訊息：Sync、MsgSeqNum、SendingTime、SBE 標頭、價格（int64 PRICE9）、數量、商品代碼、RptSeq、AggressorSide、XOR 檢查碼
- [x] Python 腳本模擬台指期 tick，經 UART 送進板子
- [x] UART RX → 組位元組 FSM → 帶 valid 的訊息結構（AXI-Stream valid/ready）
- [x] 交付：七段顯示最新成交價，並用 UART 回傳核對

### 階段 B：串流計算（2 週）

- [x] 決定定點數格式，不用浮點數
- [x] SMA：BRAM 環形緩衝區 + running sum，固定週期內算完
- [x] EMA：α = 2⁻ᵏ，用位移取代乘法
- [x] VWAP：DSP48 乘加，思考如何避開除法
- [x] 交付：均線交叉亮 LED 並送出下單訊息，記錄 tick → 訊號的 clock cycle 數

### 階段 C：Order book（3 週）

- [x] 參考 Nasdaq ITCH 公開規格，簡化成 add / modify / delete
- [x] 以價格為索引的 BRAM 陣列（價格減基準價當地址），bid / ask 各一
- [x] 解決價位清空後找新 best bid/ask：比較線性搜尋與優先編碼器
- [x] cocotb 隨機產生數萬筆訊息，與 Python 版 order book 逐筆比對
- [x] 交付：top-of-book 變動即經 UART 輸出

### 階段 D：乙太網路封包解析（4 週）

- [x] 確認 PHY（LAN8720A，10/100 RMII，50 MHz 參考時脈）
- [x] RMII 2-bit 資料 → byte → preamble/SFD → Ethernet 標頭 → IPv4 → UDP → payload
- [x] CRC32 檢查
- [x] PC 端用 Python 送 UDP，網路線直連，Wireshark 除錯
- [x] 實作 cut-through：封包收完前就開始解析
- [x] 交付：電腦送 UDP 行情，FPGA 回傳 UDP 封包（PC 設靜態 ARP）

### 階段 E：延遲量測與優化（持續）

- [x] 進出口加 cycle counter 時間戳，用 ILA 抓板上波形
- [x] 比較 store-and-forward 與 cut-through
- [x] 調整 pipeline 深度、試著拉高時脈
- [x] 對照組：同邏輯用 C 在電腦跑，比較 round-trip 時間
- [ ] 整理成作品集（程式碼、testbench、延遲量測結果）← 這個 repo

## 工具與參考資源

| 用途 | 工具 / 資源 |
|---|---|
| 合成、實作、燒錄 | Vivado 2025.2.1 Standard Edition |
| 板子設定 | Digilent vivado-boards、digilent-xdc（GitHub） |
| Python testbench | cocotb + Icarus Verilog 或 Verilator |
| 波形 | GTKWave、Vivado ILA |
| 封包測試 | Python scapy、Wireshark |
| 訊息格式參考 | Nasdaq TotalView-ITCH 5.0 公開規格 |

**認知提醒**：業界用 10/25G 網路與 UltraScale+ 或 Alveo 等級硬體，100 Mbps 只用來學架構。

## 參考

- AMD Licensing FAQ（2026.1 分級授權與 Standard Edition）
- AMD Design Tools Downloads 2025.2
