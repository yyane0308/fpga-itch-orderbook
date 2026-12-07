# 階段 D／E：乙太網路系統的演進紀錄

這個資料夾保存 `top.v` 從「只會收幀」一路長到最終系統的各個版本，以及當時搭配的舊版模組、XDC 與 Python 腳本。

**這些快照只供參考，沒有接進 `sim/run.sh`，也不在 `scripts/build.tcl` 裡。** 要合成或模擬請用頂層 `rtl/` 的最終版；最終系統的說明見 [docs/design.md](../../docs/design.md)，上板步驟見 [docs/setup.md](../../docs/setup.md)，延遲數據見 [docs/latency.md](../../docs/latency.md)。

階段 D（步驟 1–6）把行情介面從 UART 換成乙太網路；階段 E（步驟 7–10）做延遲量測與優化。全程使用同一個 Vivado 專案與同一顆 `clk_wiz_0`（50 MHz）。

## 十個步驟

| # | 檔案 | 新增的內容 | 驗證方式 | 上板結果 |
|---|---|---|---|---|
| 1 | `rtl/top_1_frame_check.v` | 50 MHz 時脈經 ODDR 給 PHY、PHY 重置、`rmii_rx` + `eth_frame_check`（CRC32）；TX 腳固定 0 | 模擬 `tb_eth`：200 幀，180 正確、20 錯誤、90 幀是給 FPGA MAC。上板送 100 個 UDP 封包 | 兩端 link 燈亮；LED15–8 顯示 100（LED14、13、10 亮），CRC 錯誤計數為 0 |
| 2 | `rtl/top_2_udp_rx.v` | `udp_rx`（標頭檢查、cut-through）+ `payload_crc`，七段顯示所有 payload 的 CRC32 | 模擬 `tb_udp`：300 幀，good 184、bad 26、CRC32 `2D5D72F6`。上板 `send_udp.py` 送 200 個（180 個到 port 5000、20 個到 5001） | 七段 `DD220B1C` 與 Python 相同（180 個 payload、122,396 bytes）；LED 顯示 180，錯誤計數 0 |
| 3 | `rtl/top_3_mold_book.v` | `mold_itch_rx` → `book_core` → `bbo_tracker` → `bbo_hash`，七段顯示 BBO 雜湊 | 模擬 `tb_mold`（2,000 則，含心跳與別的 port）。上板 `send_mold.py`：20,000 則、4,419 個封包 | 七段 `077282BD` 相符；缺號與錯誤計數為 0；傳送花了 69 秒（見問題 6） |
| 4 | `rtl/top_4_udp_tx_reports.v` | BBO 變動偵測、單一槽合併、`udp_tx`、下降沿輸出暫存器 | 模擬 `tb_udp_tx`（loopback）：5 幀全對、payload 110/110。上板 `verify_eth_1_no_reset.py` + Wireshark | PASS：20,000 則 / 4,419 封包 / 2.21 秒；BBO 變動 9,005 次，收到 7,867 筆回報全部正確，合併 1,138 次；雜湊 `077282BD` |
| 5 | `rtl/top_5_session_reset.v` | System Event "O" 重置：`book_core` 的 epoch、`bbo_tracker` 清點陣圖、`bbo_hash` 與 top 的序號歸零；Session 改變不算缺號 | 上板連續執行 `verify_eth.py`，不重新燒錄 | 第二次起 FAIL：序號從 20,002 接著數、出現買價高於賣價（見問題 7）。資源 4,381 → 4,470 LUT、BRAM 5.5 → 6.5 |
| 6 | `rtl/top_6_reset_debug_leds.v` | 兩個 4 位元除錯計數器：LED3–0 = S 訊息數、LED7–4 = `up_clear` 次數 | `send_reset.py` 單送一則 S，再連續 5 次 `verify_eth.py` | 單送 S 後 LED0、LED4 亮；5 次全部 PASS、mismatches 0（各次回報 7,874 / 7,903 / 7,916 / 7,791 / 7,900 筆）；最後兩個計數器都是 6 |
| 7 | `rtl/top_7_latency_counters.v` | `cyc` 計數器、`t_msg` / `pend_t`、`lat_min` / `lat_max`，SW0 切換七段顯示 | `verify_eth.py` 後撥 SW0 | PASS；七段 `000B 016A`：最小 11 個時脈（220 ns）、最大 362 個時脈（7.24 μs）；該次送出 7,950 筆回報 |
| 8 | `rtl/top_8_ila.v` | 例化 `ila_0`（10 個 probe，深度 1024） | 觸發條件 `pend && tx_ready`，位置 512 | 波形上逐級看到 `m_valid` → `up_valid`（+3）→ `bbo_valid`（+4），觸發點 `lat_now` = 11。資源 5,842 LUT / 7.5 BRAM（ILA 約多 1,400 LUT、1 個 BRAM） |
| 9 | `rtl/top_9_saf_switch.v` | `saf_buffer` 與 SW1 切換；時間戳改為跟著每個 byte 走（`feed_ts`）；ILA probe0 改接 `feed_valid` | 兩種模式各跑 `verify_eth.py`，都 PASS | cut-through `000B 016A`；store-and-forward `0047 0488`（71 / 1,160 個時脈）。回報／合併：7,880 / 1,167 對 6,355 / 2,776。WNS 7.004 ns |
| 10 | `rtl/top.v`、`rtl/book/bbo_tracker.v`（頂層最終版） | 時序優化：變動偵測改比較價位編號；`up_clear` 打一拍並限制扇出 | timing report + 上板 | 全週期最差 slack 7.004 → 8.480 → 9.538 ns（估計 Fmax 約 77 → 87 → 96 MHz）；上板 `000B 016A`、`000B 0166`，最小延遲維持 11 |

延遲的拆解、SAF 的分析與軟體比較在 [docs/latency.md](../../docs/latency.md)，這裡只列當時看到的讀值。步驟 3 的模擬在當時沒有留下數字；目前 `sim/run.sh eth_mold` 以最終版模組跑同一個 testbench。

## 各版本要搭配的檔案

`top_N` 都是完整的頂層模組（模組名稱都是 `top`），一次只能用一個。

| 里程碑 | 其他模組 | XDC | Python |
|---|---|---|---|
| 1 | `rtl/eth/rmii_rx.v`、`sim/support/eth_frame_check.v` | `xdc/top_1_frame_check.xdc`（時脈、PHY、LED） | `py/send_udp_2_router_100pkts.py` |
| 2 | `rmii_rx`、`rtl/eth/udp_rx.v`、`sim/support/payload_crc.v` | `xdc/top_2_udp_rx_7seg.xdc`（加七段） | `sw/python/send_udp.py` |
| 3 | 加 `rtl/mold_itch_rx_1_no_reset.v`、`rtl/bbo_hash_1_no_clear.v`，以及階段 C 的 `book_core.v`、`bbo_tracker.v`（`stages/c_orderbook_uart/rtl/`） | 同上 | `sw/python/send_mold.py` |
| 4 | 同 3，加 `rtl/eth/udp_tx.v` | 同上 | `py/verify_eth_1_no_reset.py` |
| 5–6 | 頂層的 `mold_itch_rx.v`、`book_core.v`、`bbo_hash.v`；`rtl/bbo_tracker_2_up_clear.v` | 同上 | `sw/python/verify_eth.py`、`send_reset.py` |
| 7–8 | 同 5–6；8 另需 `ila_0` IP | `xdc/top_7_sw0.xdc`（加 SW0） | 同上 |
| 9 | 同 8，加 `rtl/eth/saf_buffer.v` | `constraints/nexys_a7_eth.xdc`（加 SW1） | 同上 |
| 10 | 全部用頂層 `rtl/` | 同上 | 同上 |

補充：

- `mold_itch_rx_1_no_reset.v`：沒有 Session 判斷，也不認得 S 訊息。`bbo_hash_1_no_clear.v`：沒有 `clear` 輸入。
- `bbo_tracker_2_up_clear.v`：`up_clear` 直接清點陣圖；最終版多了 `clr_r` 那一拍與 `max_fanout`。檔名的「2」是相對於階段 C 的第一版。
- `py/send_udp_1_direct_192.168.50.2.py`：最初「PC 與板子直連、各設靜態 IP」方案的腳本，實際沒有用到。
- `sw/python/verify_eth.py` 是最後的版本，比步驟 5 當時多了「目標 IP 可由命令列指定」。
- `send_mold.py` 固定 Session、固定種子、不送 S 訊息；對有重置功能的版本仍可使用，但每次都要重新燒錄才對得上雜湊。
- 各里程碑的 LED 定義不同，以各檔案最後的 `assign LED` 為準。

## 實際遇到的問題

1. **`New-NetNeighbor` 存取被拒。** 要用系統管理員身分開 PowerShell。
2. **原本打算 PC 與板子直連，後來改接同一台交換器。** PC 的有線網路孔其實已經接在路由器上。改成把板子接到路由器的 LAN 埠、FPGA 的 IP 改用同網段且在 DHCP 範圍外的 192.168.1.250，PC 的網路設定完全不用動。
3. **板子與交換器的 link 燈都不亮。** 當時還沒燒錄。PHY 沒有自己的時脈，要等 bitstream 提供 50 MHz 才會建立連線；燒錄後兩個燈都亮了。
4. **`New-NetNeighbor` 報紀錄已存在。** 先前 ping 過這個位址，留下一筆 Unreachable 的暫時 ARP 紀錄。先 `Remove-NetNeighbor` 再新增。另外這筆靜態紀錄重開機後會消失。
5. **`tb_udp` 按 run all 沒有反應。** testbench 檔案建了但內容是空的（Scope 底下沒有子模組）。貼上內容存檔後正常。
6. **送 20,000 則訊息花了 69 秒。** Windows 的 `time.sleep(0.001)` 實際約睡 15 ms。`verify_eth.py` 改用 `perf_counter` 忙等待後是 2.21 秒。
7. **重置功能一直失敗。** 步驟 5 第二次執行就 FAIL，回報的序號接著上一輪數下去（20,002、20,003…），而且出現買價高於賣價的 BBO。
   - 第一次檢查發現 bitstream 是舊的：Design Runs 的 Start 還停在早上，而且沒有顯示 Out-of-date。Reset Runs 重跑之後，結果仍然一樣。
   - 於是加上兩個 LED 計數器（步驟 6）並寫了 `send_reset.py`，把「S 訊息有沒有被解析」與「`up_clear` 有沒有產生」分開觀察。
   - 除錯版每一步都正確，連續 5 次 PASS，而它與步驟 5 的差別只有 LED。
   - 真正的原因沒有被直接證實。比較可能的解釋是先前失敗時板子上跑的並不是新的設計（例如還沒 Program 就先跑了 Python），而不是邏輯有錯。
8. **步驟 7 燒錄後 SW0 沒有反應。** LED 計數器顯示 7，也就是接著上一輪的 6 繼續數，表示新的 bitstream 根本沒有燒進去。重新 Generate、Program 後正常。當時是 XDC 沒換成有 SW0 的版本，還是單純漏了 Program，沒有確認。
9. **Generate Bitstream 沒有動作，`synth_1` / `impl_1` 停在 Scripts Generated。** `top.v` 已經引用 `ila_0`，但這個 IP 還沒建立。
10. **`ila_0_synth_1` 顯示 Running 超過 20 分鐘。** 實際上早就做完，只是 GUI 沒有更新。Cancel、關閉專案再重開。
11. **重開專案後顯示 Out-of-date，而 Reset Runs 是灰色的。** bitstream 其實已經產生，直接 Program 即可，或重新 Generate 一次。
12. **加上 store-and-forward 之後，ILA 波形清單裡找不到 `pay_valid`。** probe0 改接 `feed_valid` 了，屬正常；probe 寬度相同，IP 不用重新設定。

從 7、8 兩次養成的習慣：Program 之前看 Design Runs 的 Start 時間，Program 之後確認 LED 計數器歸零。完整的檢查清單在 [docs/setup.md](../../docs/setup.md)。
