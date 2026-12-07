# 基礎階段：九個暖身練習

進入 HFT 相關階段之前的基本功：從「開關直通 LED」一路做到「非同步 FIFO 跨時脈域」，每個練習只加入一個新觀念，並盡量走完「寫 Verilog → 模擬 → 產生 bitstream → 上板驗證」的完整流程。

- 開發板：Digilent Nexys A7-100T（`xc7a100tcsg324-1`），板上 100 MHz 時脈
- 工具：Vivado 2025.2.1 Standard；03–07 另可用 Icarus Verilog 模擬
- 每個資料夾都是一個獨立的 Vivado 專案來源：`top.v`（設計）、`top.xdc`（約束）、`tb_*.v`（testbench）
- 編號依實際完成順序。原計畫中的 VGA 練習因為手邊沒有螢幕而跳過，沒有任何程式碼
- XDC 腳位上板後全部正常運作，但沒有與 Digilent 的 master XDC 逐行核對過

## 總覽

| 練習 | 學到什麼 | 檔案 | 驗證方式 |
|---|---|---|---|
| `01_led_switch` | Verilog → XDC → bitstream → JTAG 燒錄流程 | `top.v` `top.xdc` | 只上板 |
| `02_led_blink` | 計數器分頻、`parameter`、第一個 testbench | `top.v` `top.xdc` `tb_top.v` | 模擬（只印間隔，不自我檢查）＋上板 |
| `03_comb_logic` | 模組實例化、加法器／解碼器／多工器、自我檢查 testbench | `top.v` `top.xdc` `tb_top.v` | `basics_comb_logic` ＋上板 |
| `04_debounce` | 兩級同步器、debounce、上升沿偵測 | `top.v` `top.xdc` `tb_debounce.v` | `basics_debounce` ＋上板 |
| `05_bcd_calc` | BCD 加法、七段顯示器掃描 | `top.v` `top.xdc` `tb_bcd.v` | `basics_bcd_calc` ＋上板 |
| `06_lock_fsm` | 兩段式 Moore 狀態機 | `top.v` `top.xdc` `tb_lock.v` | `basics_lock_fsm` ＋上板 |
| `07_uart_echo` | UART 收發（115200 8N1） | `top.v` `top.xdc` `tb_uart.v`、`sw/python/uart_test.py` | `basics_uart_echo` ＋上板 |
| `08_clk_wiz` | Clocking Wizard（MMCM）、timing report | `top.v` `top.xdc` `tb_clk.v` | Vivado 模擬＋上板 |
| `09_uart_fifo` | 非同步 FIFO、跨時脈域 | `top.v` `top.xdc` `tb_top.v`、`sw/python/fifo_test.py` | Vivado 模擬＋上板 |

## 模擬方式

03–07 不需要 Vivado，在 repo 根目錄執行：

```sh
sim/run.sh basics            # 跑全部五個
sim/run.sh basics_uart_echo  # 只跑名稱符合的
```

每個測試會印一行 `PASS`／`FAIL`，詳細輸出在 `sim/build/<測試名稱>/run.log`。

- 02 的 testbench 只印出翻轉時間，沒有 PASS 判定，所以不在 `sim/run.sh` 裡。
- 08、09 用到 Vivado IP（`clk_wiz_0`、`fifo_generator_0`），只能在 Vivado 裡模擬。
- 在 Vivado 模擬時，把 testbench 加到 Simulation Sources、設為 `sim_1` 的頂層，再 Run Behavioral Simulation。預設只跑 1000 ns，各練習是否需要再下 `run all` 見下文。

## 01_led_switch — 開關控制 LED

- 功能：16 個開關直通 16 顆 LED（`assign LED = SW`）。
- 上板：16 顆都能點亮、關閉。沒有模擬。
- 報告：LUT = 0、FF = 0；Total Power 顯示 12.060 W，是沒有時脈約束造成的高估，可忽略。
- 坑：SW8、SW9 的 `IOSTANDARD` 是 `LVCMOS18`，不是打錯。
- 坑：JTAG 燒錄的設計斷電就消失；這塊板子重新上電後是空白的（DONE 燈不亮），不會回到出廠示範。

## 02_led_blink — LED 閃爍與第一個 testbench

- 功能：100 MHz 計數器分頻，LED0 每 `HALF_PERIOD` 個時脈翻轉一次（預設 50_000_000 ＝ 0.5 秒）。`HALF_PERIOD` 是 `parameter`，testbench 覆寫成 10。
- 模擬：預設的 1000 ns 就會跑到 `$finish`。LED0 第一次翻轉在 95 ns，之後每 100 ns 一次，console 印出 `t=995 ns`、`interval=100 ns`。
- 上板：50_000_000 時一秒閃一次；改成 5_000_000 後明顯快很多。（上板當時是 `localparam` 寫法，之後才改成現在的 `parameter` 版。）
- 坑：改了 `top.v` 卻沒重跑 Generate Bitstream（右上角顯示 Out-of-date），燒進去的還是舊的 `top.bit`，看不出頻率變化。
- 坑：`%t` 預設以 timescale 的精度（ps）顯示，格式字串卻寫死 `ns`，印出 `t=995000 ns`。解法是加 `$timeformat(-9, 0, " ns", 0)` 並拿掉字串裡的 `ns`。
- 坑：模擬跑完後才拖進波形的訊號沒有資料，要 `restart` 再 `run all`。波形視窗的 |◀、▶| 只是移動畫面，不是 Restart／Run All。
- 坑：只改 testbench 要用 Relaunch Simulation，不是 Restart。

## 03_comb_logic — 開關計算機

- 功能：`adder4`、`decoder3to8`、`top` 三個模組放在同一個 `top.v`。A = SW[3:0]、B = SW[7:4]，SW[15:14] 選模式：

  | SW[15:14] | LED 顯示 |
  |---|---|
  | `00` | A + B（5 位元） |
  | `01` | 3 對 8 解碼（輸入 SW[2:0]） |
  | `10` | A AND B |
  | `11` | A XOR B |

- 模擬：testbench 窮舉 1024 組輸入與參考模型比對。在 Vivado 要 `run all`（跑到 10,240 ns），結果 `PASS: all 1024 cases correct`。
- 反向驗證：故意把 `a ^ b` 改成 `a | b`，testbench 回報 `FAILED: 175 errors`，確認它真的抓得到錯。
- 上板：四種模式全部正確。
- 報告：LUT = 11、FF = 0；Total Power 7.5 W 同樣是沒有時脈約束的高估值。
- 坑：還沒啟動模擬就在 Tcl Console 下 `run all` 會報錯。
- 備註：合成時 SW8–SW13 未使用的警告是正常的；`top.xdc` 與 01 的完全相同。

## 04_debounce — 按鈕 debounce

- 功能：`debounce` 模組要求輸入連續穩定 `STABLE_CYCLES`（預設 1_000_000 個時脈＝10 ms）才採信新值。`top` 先用兩級同步器接按鈕，再對同一顆按鈕做兩種計數。
- 按鈕／LED：BTNC 計數、BTNU 歸零；LED15–8 ＝未 debounce 的計數，LED7–0 ＝ debounce 後的計數。
- 模擬：`tb_debounce` 把 `STABLE_CYCLES` 縮成 20，模擬兩次帶彈跳的按壓。在 Vivado 要 `run all`，結果 `PASS: 2 presses -> 2 rising edges`（3,100 ns 結束）。
- 上板：按 5 下，debounce 側顯示 5、未 debounce 側顯示 7；繼續按到 debounce 側 63 時，未 debounce 側是 77（多算 14 次）。
- 坑：模擬頂層還是 `top` 而不是 `tb_debounce` 時，時脈是 Z，`run all` 沒有任何反應。要在 `sim_1` 對 testbench 按右鍵 Set as Top。

## 05_bcd_calc — 兩位數十進位加法器與七段顯示器

- 功能：`bcd_add2` 逐位做 BCD 加法（超過 9 就減 10 並進位）；`top` 掃描 8 位數七段顯示器，每約 1.3 ms 換一位。
- 開關：SW15–12 ＝ A 十位、SW11–8 ＝ A 個位、SW7–4 ＝ B 十位、SW3–0 ＝ B 個位。
- 顯示：由左到右為 A 兩位、B 兩位、一格空白、和三位（前導零不顯示）。任一輸入位數大於 9 時，該位與和都顯示 `E`。`SEG`、`AN` 都是低電位亮。
- 模擬：`tb_bcd` 測的是 `bcd_add2`（不是 `top`），窮舉 00–99 兩兩相加。在 Vivado 要 `run all`，結果 `PASS: all 10000 cases correct`。
- 上板：47 + 38 = 85、99 + 99 = 198 顯示正確，輸入超過 9 時顯示 `E`。
- 想用肉眼看掃描過程，可以暫時把 `refresh` 加寬成 27 位元、`idx` 改取 `[26:24]`；repo 裡保留的是 20 位元的原版。

## 06_lock_fsm — 密碼鎖狀態機

- 功能：`btn_pulse`（同步 → debounce → 上升沿，每按一下輸出一個時脈寬的脈衝）、`lock_fsm`（兩段式 Moore FSM）、`top`。
- 操作：密碼順序是 BTNU → BTNL → BTNR → BTND；按錯進入失敗狀態，開鎖與失敗狀態都只能用 BTNC 離開（重新上鎖）。
- LED：LED3–0 顯示進度（每輸對一碼多亮一顆）；RGB LED LD16 綠燈＝開鎖、紅燈＝失敗。
- 模擬：`tb_lock` 只測 `lock_fsm`，直接送脈衝、不經過 debounce。輸出 7 行 `ok:` 加上 `PASS: all lock tests correct`，590 ns 結束，在 Vivado 預設的 1000 ns 內就跑完。
- 上板：正確順序亮綠燈，按錯亮紅燈。
- 坑：測試已經在 1000 ns 內 `$finish`，這時再下 `run all`，XSim 會無視 `$finish` 一直跑下去（當時跑到約 6.98 億 ns 才按 Cancel）。

## 07_uart_echo — UART 回音機

- 功能：`uart_rx`、`uart_tx`（115200 8N1，`CLKS_PER_BIT` = 868）加上 `top`，收到什麼就回傳什麼。LED7–0 ＝最後收到的字元，LED15–8 ＝收到的字元數。
- 模擬：`tb_uart` 把 TX 直接接回 RX（`CLKS_PER_BIT` 縮成 16），送 26 個位元組。在 Vivado 要 `run all`，結果 `PASS: all 26 bytes received correctly`（41,955 ns 結束）。
- 上板：電腦端先 `pip install pyserial`，用 `python -m serial.tools.list_ports` 找出序列埠，把 `sw/python/uart_test.py` 的 `PORT`（目前是 `COM3`）改成自己的埠再執行。腳本送出 `Hello FPGA!`，收到相同內容後印 `OK`。
- 坑：第一版 `top` 上板後只收到 `H l o F G !`，每隔一個字元掉一個。原因是電腦連續送資料時，下一個 `rx_valid` 到達的那一刻 TX 還差 1 個時脈才結束，`start` 被忽略。現在的 `top` 加了 1 位元組緩衝（`pend`／`pend_data`），TX 空閒才送出。
- 坑：testbench 每筆都 `wait(!tx_busy)` 才送下一筆，而且只測 `uart_tx`／`uart_rx`、不包含 `top`，所以抓不到上面的問題；1 位元組緩衝目前沒有對應的 testbench。
- 坑：Tera Term 安裝檔被報病毒，改用 pyserial（`python -m serial.tools.miniterm` 或腳本）。
- 坑：執行腳本時說找不到檔案，是終端機的目前目錄和檔案差了一層。
- 坑：Windows 上 Generate Bitstream 曾在啟動 `impl_1` 時失敗（錯誤訊息裡帶著「操作順利完成」），等合成跑完再按一次就成功。

## 08_clk_wiz — Clocking Wizard 與 timing report

- 功能：MMCM 產生 100／50／200 MHz，三個相同的 27 位元計數器各取 bit 26 接到 LED。LED2 ＝ 200 MHz、LED1 ＝ 100 MHz、LED0 ＝ 50 MHz、LED15 ＝ `locked`。
- IP 設定（IP Catalog → Clocking Wizard，Component Name `clk_wiz_0`）：

  | 分頁 | 設定 |
  |---|---|
  | Clocking Options | 全部預設：Primitive = MMCM，`clk_in1` = 100.000 MHz |
  | Output Clocks | `clk_out1` = 100.000、`clk_out2` = 50.000、`clk_out3` = 200.000 MHz |
  | 選用埠 | 取消勾選 `reset`，保留 `locked` |

  產生的埠：`clk_in1`、`clk_out1`、`clk_out2`、`clk_out3`、`locked`。
- 模擬（只能在 Vivado）：`tb_clk` 設為頂層，預設的 1000 ns 內就跑完，不要再 `run all`。Objects 視窗量到 `p100 = 10.0`、`p50 = 20.0`、`p200 = 5.0`（ns）。模擬預期輸出是三行週期加上 `PASS: all clock periods correct`。
- 上板：三顆 LED 的閃爍速度為 1:2:4。
- Timing（修正 XDC 之前的那次實作）：WNS 2.391 ns、WHS 0.185 ns、WPWS 2.000 ns，Failing Endpoints 0。
- 坑：輸入時脈被定義了兩次（`top.xdc` 的 `create_clock` 加上 Clocking Wizard 自帶的約束）。Methodology 報告共 26 項：TIMING-6 Critical ×6、TIMING-56 Warning ×4、TIMING-18 Warning ×16，Clock Summary 列出 10 個時脈。這不能忽略；刪掉 `top.xdc` 的 `create_clock`、只留腳位之後，Methodology 降到 16 項。修正後沒有重新記錄 WNS。
- 坑：保留 `reset` 腳卻沒接好，模擬時 MMCM 會鎖不住，所以直接取消 `reset`。
- 已知小問題：`tb_clk.v` 的 `"MMCM locked at %0t ns"` 沒有搭配 `$timeformat`，印出的數值其實是 ps（與 02 同類），未修正。

## 09_uart_fifo — 非同步 FIFO 與跨時脈域

- 功能：UART RX（100 MHz 域）→ 非同步 FIFO → 轉大寫、每個字元送兩次 → UART TX（200 MHz 域，`TX_CPB` = 1736）。FIFO 是唯一跨越兩個時脈域的地方；FIFO 重置在 `locked` 之後再保持 64 個時脈。
- LED：LED15 ＝ `locked`；LED14 ＝ FIFO 溢位（一旦亮起就不會熄，要重新燒錄才清除）；LED7–0 ＝收到的字元數。
- IP 設定一（Clocking Wizard，`clk_wiz_0`）：`clk_in1` = 100.000 MHz；`clk_out1` = 100.000、`clk_out2` = 200.000 MHz（不勾 `clk_out3`）；取消 `reset`、保留 `locked`；其餘預設（MMCM）。
- IP 設定二（FIFO Generator，`fifo_generator_0`）：

  | 分頁 | 設定 |
  |---|---|
  | Basic | Interface Type = Native；Fifo Implementation = Independent Clocks Block RAM |
  | Native Ports | Read Mode = First Word Fall Through；Write Width = 8；Write Depth = 1024 |
  | Native Ports | Reset Pin、Enable Reset Synchronization、Enable Safety Circuit 三項保持勾選 |
  | 其他分頁 | 預設 |

  產生的埠：`rst`、`wr_clk`、`rd_clk`、`din`、`wr_en`、`rd_en`、`dout`、`full`、`empty`、`wr_rst_busy`、`rd_rst_busy`。
- 模擬（只能在 Vivado）：`tb_top` 設為頂層（`RX_CPB` = 16、`TX_CPB` = 32），連續送 64 個位元組、檢查 128 個回傳，必須 `run all`（約 310 μs）。結果 `PASS: 64 bytes in, 128 bytes out, all correct`，310,385 ns 結束。輸入約在 105 μs 送完，輸出持續到約 310 μs。
- 上板：執行 `sw/python/fifo_test.py`（`PORT` = `COM3`、115200、`N` = 1000）。腳本送出 1000 個隨機字元，預期收回 2000 個位元組並逐一比對；上板測試通過。
- 坑：第一次執行腳本完全沒有回應，因為這個專案還沒 Generate Bitstream（`synth_1`、`impl_1` 都是 Not started），板子上還是上一個練習的設計。
- 沒有記錄：這個專案的 timing／methodology 結果；把 `N` 加大到 3000 讓 FIFO 溢位的實驗也沒有做過的紀錄。

## 共同的坑

- **燒到舊的 bitstream**：改了程式（或開了新專案）之後沒有重跑 Generate Bitstream，板子上跑的還是舊設計。燒錄前先看右上角是不是 Out-of-date、`synth_1`／`impl_1` 是不是已完成。（02、09）
- **`$finish` 之後不要再 `run all`**：先看 Tcl Console 有沒有 `$finish called`，沒有才下 `run all`，否則 XSim 會一直跑下去。（06、08）
- **模擬頂層要設對**：`sim_1` 的頂層必須是 testbench，不是 `top`，否則時脈是 Z、什麼都不會動。（04）
- **時脈不要定義兩次**：用了 Clocking Wizard 就不要在 `top.xdc` 再寫 `create_clock`，只留腳位；TIMING-6／TIMING-56 不是可以忽略的警告。（08）
- **`%t` 的單位**：沒有 `$timeformat` 時 `%t` 以 timescale 的精度顯示，不要在格式字串裡寫死單位。（02、08）
- **testbench 通過不代表上板沒問題**：07 的掉字元問題只在電腦連續送資料時出現，而 testbench 每筆之間都等 TX 閒置。測試要涵蓋實際的輸入節奏。
- **沒有時脈約束時的功耗數字不可信**：純組合邏輯專案的 Total Power 會嚴重高估。（01、03）
- **JTAG 燒錄不會保存**：斷電後設計就消失。（01）
