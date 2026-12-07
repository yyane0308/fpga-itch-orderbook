import random
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT.parents[1] / "sw" / "python"))   # 讓 cocotb 找得到 itch_feed

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge
from cocotb_tools.runner import get_runner

from itch_feed import ItchSim, OrderBook, decode_frame, BASE, TICK, N_LEVELS


# ===== 參考模型：產生訊息串流，以及每則訊息之後的預期 BBO =====
def build_stream(seed: int, n: int):
    sim, book = ItchSim(seed=seed), OrderBook()
    stream, expected = bytearray(), []
    for _ in range(n):
        f = sim.next_frame()
        stream += f
        book.apply(decode_frame(f))
        bp, bq, ap, aq = book.bbo()
        expected.append((
            1 if bp else 0, (bp - BASE) // TICK if bp else 0, bq,
            1 if ap else 0, (ap - BASE) // TICK if ap else 0, aq,
        ))
    return bytes(stream), expected, book


# ===== 驅動器：一個 byte 一個 byte 送進去，可以隨機停頓 =====
async def drive(dut, data: bytes, idle_prob: float, rng: random.Random):
    for b in data:
        while idle_prob and rng.random() < idle_prob:
            dut.in_valid.value = 0
            await RisingEdge(dut.clk)
        dut.in_data.value = b
        dut.in_valid.value = 1
        await RisingEdge(dut.clk)
    dut.in_valid.value = 0


# ===== 監視器：每個時脈中間看一次，bbo_valid 為 1 就記下來 =====
async def monitor(dut, out: list):
    while True:
        await FallingEdge(dut.clk)
        if int(dut.bbo_valid.value):
            out.append((
                int(dut.has_bid.value), dut.bid_lvl.value.to_unsigned(), dut.bid_qty.value.to_unsigned(),
                int(dut.has_ask.value), dut.ask_lvl.value.to_unsigned(), dut.ask_qty.value.to_unsigned(),
            ))


async def run_book_test(dut, seed: int, n: int, idle_prob: float):
    stream, expected, book = build_stream(seed, n)
    dut._log.info(f"seed={seed}: {n} messages, {len(stream)} bytes, idle_prob={idle_prob}")

    dut.in_valid.value = 0
    dut.in_data.value = 0
    Clock(dut.clk, 10, unit="ns").start()
    await ClockCycles(dut.clk, 5)

    got = []
    cocotb.start_soon(monitor(dut, got))
    await drive(dut, stream, idle_prob, random.Random(seed + 1))
    await ClockCycles(dut.clk, 20)

    # 1. 每則訊息之後的 BBO 逐筆比對
    mismatches = [(i, g, e) for i, (g, e) in enumerate(zip(got, expected)) if g != e]
    for i, g, e in mismatches[:5]:
        dut._log.error(f"BBO #{i}: got {g}, expected {e}")

    # 2. 直接讀出 FPGA 內部整張價位表，跟參考模型逐格比對
    level_errors = 0
    for i in range(N_LEVELS):
        px = BASE + i * TICK
        if dut.u_book.bid_mem[i].value.to_unsigned() != book.levels["B"].get(px, 0):
            level_errors += 1
        if dut.u_book.ask_mem[i].value.to_unsigned() != book.levels["S"].get(px, 0):
            level_errors += 1

    errs = dut.err_count.value.to_unsigned()
    dut._log.info(f"BBO outputs {len(got)}/{n}, mismatches {len(mismatches)}, "
                  f"level errors {level_errors}/2048, parser errors {errs}")

    assert len(got) == n, f"expected {n} BBO outputs, got {len(got)}"
    assert not mismatches, f"{len(mismatches)} BBO mismatches"
    assert level_errors == 0, f"{level_errors} price levels differ"
    assert errs == 0, f"parser reported {errs} errors"


@cocotb.test()
async def random_full_speed(dut):
    """2 萬則隨機訊息，每個時脈一個 byte，完全不停。"""
    await run_book_test(dut, seed=101, n=20_000, idle_prob=0.0)


@cocotb.test()
async def random_with_gaps(dut):
    """1 萬則隨機訊息，30% 的時脈隨機停頓。"""
    await run_book_test(dut, seed=202, n=10_000, idle_prob=0.3)


# ===== 編譯並執行：每個測試各自一次獨立模擬，FPGA 狀態從零開始 =====
TESTS = ["random_full_speed", "random_with_gaps"]


def run():
    rtl = ROOT / "rtl"
    runner = get_runner("icarus")
    runner.build(
        sources=[rtl / "itch_parser.v", rtl / "book_core.v", rtl / "bbo_tracker.v", HERE / "itch_top.v"],
        hdl_toplevel="itch_top",
        timescale=("1ns", "1ps"),
        always=True,
    )
    for name in TESTS:
        runner.test(hdl_toplevel="itch_top", test_module="test_book", test_filter=name)


if __name__ == "__main__":
    run()
