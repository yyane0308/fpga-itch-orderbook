#!/usr/bin/env bash
# 用 Icarus Verilog 跑 repo 裡所有 Vivado testbench（不需要 Vivado）。
#
#   sim/run.sh            全部跑
#   sim/run.sh mold sys   只跑名稱含有這些字的測試
#
# 流程：Python 參考模型產生測資（.mem）→ iverilog 編譯 → vvp 執行 → 看 testbench 有沒有印 PASS。
# testbench 裡的測資路徑寫死成 Windows 上的 C:/fpga/（Vivado 用），
# 這裡編譯前會先把那段路徑拿掉，改成讀 sim/build/ 底下剛產生的檔案；repo 裡的檔案不會被改動。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/sim/build"
PY="${PYTHON:-python3}"
WIN_DIR='C:/fpga/'
mkdir -p "$BUILD"
cd "$BUILD" || exit 1

fail=0
want() {                       # 有給參數時，只跑名稱符合的測試
    [ "${#FILTER[@]}" -eq 0 ] && return 0
    for f in "${FILTER[@]}"; do [[ "$1" == *"$f"* ]] && return 0; done
    return 1
}
FILTER=("$@")

gen() {                        # gen <腳本名>：在 sim/build 裡產生測資
    [ -e ".gen_$1" ] && return 0
    if "$PY" "$ROOT/sw/python/$1.py" > "gen_$1.log" 2>&1; then touch ".gen_$1"
    else echo "  stimulus script $1.py failed, see sim/build/gen_$1.log"; return 1; fi
}

run() {                        # run <名稱> <頂層模組> <iverilog 額外參數或 -> <測資腳本或 -> <檔案...>
    local name=$1 top=$2 opt=$3 stim=$4; shift 4
    want "$name" || return 0
    local d="$BUILD/$name" i=0 srcs=()
    rm -rf "$d"; mkdir -p "$d"
    if [ "$stim" != "-" ]; then
        for s in $stim; do gen "$s" || { echo "FAIL  $name"; fail=1; return; }; done
    fi
    for f in "$@"; do
        i=$((i + 1))
        sed "s|$WIN_DIR||g" "$ROOT/$f" > "$d/${i}_$(basename "$f")"
        srcs+=("$d/${i}_$(basename "$f")")
    done
    [ "$opt" = "-" ] && opt=""
    # shellcheck disable=SC2086
    if ! iverilog -g2005 $opt -s "$top" -o "$d/sim.vvp" "${srcs[@]}" > "$d/compile.log" 2>&1; then
        echo "FAIL  $name (compile error, see sim/build/$name/compile.log)"; fail=1; return
    fi
    vvp -n "$d/sim.vvp" > "$d/run.log" 2>&1
    if grep -q "PASS" "$d/run.log" && ! grep -q "FAIL" "$d/run.log"; then
        echo "PASS  $name   $(grep PASS "$d/run.log" | tail -1)"
    else
        echo "FAIL  $name (see sim/build/$name/run.log)"; fail=1
    fi
}

B=stages/basics A=stages/a_uart_feed SB=stages/b_stream_calc C=stages/c_orderbook_uart

# ---------- 基礎階段（08_clk_wiz、09_uart_fifo 需要 Vivado IP，這裡不跑） ----------
run basics_comb_logic tb_top      - - $B/03_comb_logic/top.v $B/03_comb_logic/tb_top.v
run basics_debounce   tb_debounce - - $B/04_debounce/top.v   $B/04_debounce/tb_debounce.v
run basics_bcd_calc   tb_bcd      - - $B/05_bcd_calc/top.v   $B/05_bcd_calc/tb_bcd.v
run basics_lock_fsm   tb_lock     - - $B/06_lock_fsm/top.v   $B/06_lock_fsm/tb_lock.v
run basics_uart_echo  tb_uart     - - $B/07_uart_echo/top.v  $B/07_uart_echo/tb_uart.v

# ---------- 階段 A：Mini-MDP3 解析 ----------
run a_parser tb_parser - make_stim $A/rtl/mdp_parser.v $A/tb/tb_parser.v
run a_bcd    tb_bcd    - -         $A/rtl/bin2bcd.v $A/tb/tb_bcd.v
run a_report tb_report - -         $A/rtl/report_tx.v $A/rtl/top.v $A/rtl/mdp_parser.v $A/rtl/bin2bcd.v $A/tb/tb_report.v

# ---------- 階段 B：SMA / EMA / VWAP / 策略 ----------
run b_sma      tb_sma      - make_sma_stim      $SB/rtl/sma.v $SB/tb/tb_sma.v
run b_ema      tb_ema      - make_sma_stim      $SB/rtl/ema.v $SB/tb/tb_ema.v
run b_vwap     tb_vwap     - make_sma_stim      $SB/rtl/vwap.v $SB/tb/tb_vwap.v
run b_strategy tb_strategy - make_strategy_stim $SB/rtl/strategy.v $SB/rtl/ema.v $SB/rtl/vwap.v $SB/tb/tb_strategy.v

# ---------- 階段 C：ITCH order book（UART 版） ----------
run c_itch tb_itch - make_itch_stim $C/rtl/itch_parser.v $C/tb/tb_itch.v
run c_book tb_book - make_book_stim $C/rtl/itch_parser.v $C/rtl/book_core.v $C/tb/tb_book.v
run c_bbo  tb_bbo  - make_book_stim $C/rtl/itch_parser.v $C/rtl/book_core.v $C/rtl/bbo_tracker.v $C/tb/tb_bbo.v

# ---------- 階段 D / E：乙太網路最終系統 ----------
ETH="rtl/eth/rmii_rx.v rtl/eth/udp_rx.v"
BOOK="rtl/itch/mold_itch_rx.v rtl/book/book_core.v rtl/book/bbo_tracker.v rtl/book/bbo_hash.v"
SYS="rtl/top.v $ETH rtl/eth/udp_tx.v rtl/eth/saf_buffer.v $BOOK sim/support/xilinx_stubs.v sim/tb/tb_system.v"
run eth_frame  tb_eth    - make_eth_stim  rtl/eth/rmii_rx.v sim/support/eth_frame_check.v sim/tb/tb_eth.v
run eth_udp_rx tb_udp    - make_udp_stim  $ETH sim/support/payload_crc.v sim/tb/tb_udp.v
run eth_mold   tb_mold   - make_mold_stim $ETH $BOOK sim/tb/tb_mold.v
run eth_udp_tx tb_udp_tx - -              $ETH rtl/eth/udp_tx.v sim/tb/tb_udp_tx.v
run sys_cut_through tb_system "-Ptb_system.SAF=0" make_mold_stim $SYS
run sys_store_fwd   tb_system "-Ptb_system.SAF=1" make_mold_stim $SYS

exit $fail
