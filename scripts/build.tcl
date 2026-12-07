# 重建最終系統（乙太網路 ITCH order book）的 Vivado 專案
#
# 用法（在 repo 根目錄）：
#   vivado -mode batch -source scripts/build.tcl                  只建立專案與 IP
#   vivado -mode batch -source scripts/build.tcl -tclargs bit     一路跑到 bitstream
# 或在 Vivado 的 Tcl Console：
#   cd <repo 根目錄>
#   source scripts/build.tcl
#
# 專案會建在 vivado/eth_itch/（已列入 .gitignore）。
# 針對 Vivado 2025.2.1 寫的；這支腳本是整理 repo 時依照原本 GUI 裡的設定寫出來的，
# 還沒有在 Vivado 裡實際跑過，第一次使用時請留意 IP 屬性名稱有沒有因版本不同而報錯。

set script_dir [file dirname [file normalize [info script]]]
set root       [file dirname $script_dir]
set proj_name  eth_itch
set proj_dir   [file join $root vivado $proj_name]
set part       xc7a100tcsg324-1          ;# Nexys A7-100T

create_project $proj_name $proj_dir -part $part -force
set_property target_language Verilog [current_project]

# ---------- 設計原始碼 ----------
add_files -norecurse [list \
    [file join $root rtl top.v] \
    [file join $root rtl eth rmii_rx.v] \
    [file join $root rtl eth udp_rx.v] \
    [file join $root rtl eth udp_tx.v] \
    [file join $root rtl eth saf_buffer.v] \
    [file join $root rtl itch mold_itch_rx.v] \
    [file join $root rtl book book_core.v] \
    [file join $root rtl book bbo_tracker.v] \
    [file join $root rtl book bbo_hash.v] \
]
set_property top top [current_fileset]

# ---------- 約束 ----------
add_files -fileset constrs_1 -norecurse [file join $root constraints nexys_a7_eth.xdc]

# ---------- 模擬用的檔案 ----------
# testbench 讀的 .mem 測資路徑寫死在各個 tb 的 localparam（C:/fpga/），
# 換電腦時要改成 sw/python/make_*_stim.py 實際輸出的位置。
add_files -fileset sim_1 -norecurse [list \
    [file join $root sim tb tb_eth.v] \
    [file join $root sim tb tb_udp.v] \
    [file join $root sim tb tb_mold.v] \
    [file join $root sim tb tb_udp_tx.v] \
    [file join $root sim support eth_frame_check.v] \
    [file join $root sim support payload_crc.v] \
]
set_property top tb_mold [get_filesets sim_1]

# ---------- IP：Clocking Wizard（100 MHz → 50 MHz，不要 reset、保留 locked） ----------
create_ip -name clk_wiz -vendor xilinx.com -library ip -module_name clk_wiz_0
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ               {100.000} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {50.000} \
    CONFIG.USE_RESET                  {false} \
    CONFIG.USE_LOCKED                 {true} \
] [get_ips clk_wiz_0]

# ---------- IP：ILA（10 個探針、深度 1024，接法見 rtl/top.v 最後的 u_ila） ----------
#   probe0 feed_valid   probe1 m_valid     probe2 m_type[7:0]   probe3 up_valid   probe4 bbo_valid
#   probe5 changed      probe6 pend        probe7 tx_ready      probe8 txen       probe9 lat_now[15:0]
create_ip -name ila -vendor xilinx.com -library ip -module_name ila_0
set_property -dict [list \
    CONFIG.C_MONITOR_TYPE  {Native} \
    CONFIG.C_NUM_OF_PROBES {10} \
    CONFIG.C_DATA_DEPTH    {1024} \
    CONFIG.C_PROBE0_WIDTH  {1} \
    CONFIG.C_PROBE1_WIDTH  {1} \
    CONFIG.C_PROBE2_WIDTH  {8} \
    CONFIG.C_PROBE3_WIDTH  {1} \
    CONFIG.C_PROBE4_WIDTH  {1} \
    CONFIG.C_PROBE5_WIDTH  {1} \
    CONFIG.C_PROBE6_WIDTH  {1} \
    CONFIG.C_PROBE7_WIDTH  {1} \
    CONFIG.C_PROBE8_WIDTH  {1} \
    CONFIG.C_PROBE9_WIDTH  {16} \
] [get_ips ila_0]

generate_target all [get_ips]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "專案已建立：[file join $proj_dir $proj_name.xpr]"

# ---------- 選擇性：一路跑到 bitstream ----------
if {[lsearch -exact $argv bit] >= 0} {
    launch_runs impl_1 -to_step write_bitstream -jobs 4
    wait_on_run impl_1
    puts "bitstream：[file join $proj_dir $proj_name.runs impl_1 top.bit]"
    puts "除錯探針：[file join $proj_dir $proj_name.runs impl_1 top.ltx]"
}
