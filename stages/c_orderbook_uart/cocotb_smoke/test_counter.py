from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles
from cocotb_tools.runner import get_runner


@cocotb.test()
async def count_up(dut):
    """重置後每個時脈加 1。"""
    Clock(dut.clk, 10, unit="ns").start()     # 100 MHz 時脈

    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 1)

    before = dut.count.value.to_unsigned()
    await ClockCycles(dut.clk, 10)
    after = dut.count.value.to_unsigned()

    dut._log.info(f"count: {before} -> {after}")
    assert after - before == 10, f"expected +10, got {after - before}"


def run():
    here = Path(__file__).resolve().parent
    runner = get_runner("icarus")
    runner.build(
        sources=[here / "counter.v"],
        hdl_toplevel="counter",
        timescale=("1ns", "1ps"),     # 時間單位 1 ns、精度 1 ps
        always=True,
    )
    runner.test(hdl_toplevel="counter", test_module="test_counter")


if __name__ == "__main__":
    run()
