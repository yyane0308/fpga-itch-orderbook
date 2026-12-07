> English translation of [latency.md](latency.md).

# Latency Measurements and Comparison

This document collects all the measurements from stage E: the FPGA's tick-to-trade latency, the difference between cut-through and store-and-forward, the timing slack before and after timing optimization, and the results of running the same order book in C on Linux.

The system clock is 50 MHz (the reference clock mandated by RMII); 1 clock cycle = 20 ns. For the design description see [design.md](design.en.md); for the steps to reproduce see [setup.md (Chinese)](setup.md).

## What is being measured

- **Start point**: the clock cycle in which the last byte of the ITCH message that causes the BBO to change is received by the FPGA from the network.
- **End point**: the clock cycle in which TXEN of the report packet goes high (the preamble starts being sent).

`top.v` contains a free-running counter, `cyc`. Each incoming byte carries the current `cyc` with it, and when the message has been parsed this is recorded as `t_msg`; when the BBO changes it is stored into `pend_t`; in the cycle in which `udp_tx` takes over, `lat_now = cyc + 1 − pend_t` is taken and `lat_min`/`lat_max` are updated. With SW0 flipped up, the left 4 digits of the seven-segment display show the minimum and the right 4 digits show the maximum (clock-cycle counts in hexadecimal). They are reset to zero every time a System Event `O` (new trading day) is received, so each run of `verify_eth.py` is an independent set of statistics.

In store-and-forward mode, the arrival time is recorded when the byte is stored into the buffer, so the measured latency includes the time spent waiting in the buffer.

## FPGA: counter reading of 11 clock cycles

| Stage | Clock cycles |
|---|---|
| Last byte of the message → `mold_itch_rx` outputs the message (`m_valid`) | 2 |
| `book_core`: update the order table and the price-level table (`up_valid`) | 3 |
| `bbo_tracker`: bitmap + two-level priority encoder finds the best price (`bbo_valid`) | 4 |
| `top`: detect the BBO change and put it into the pending slot (`pend`) | 1 |
| `udp_tx` takes over; the counter is sampled in this cycle and 1 is added | 1 |
| **Counter reading** | **11 (220 ns)** |

**The counter under-reports the actual value by 1 clock cycle.** The "+1" in `lat_now` assumes that TXEN goes high in the cycle right after `udp_tx` takes over, but `udp_tx` first goes from IDLE into PRE, and only in the cycle after that sets the `txen` register to 1. While tidying up the repo this was checked cycle by cycle in the system simulation: from the last byte to the `txen` register going high is **12 clock cycles (240 ns)**, and `ETH_TXEN` on the pin is another half clock cycle later because it passes through a falling-edge output register. All the other numbers in this document are counter readings; every mode uses the same counter, so comparisons between them are unaffected. When quoting an absolute value, please add this 1 clock cycle.

Measured on the board (cut-through, one run of `verify_eth.py` with 20,000 messages), the seven-segment display shows `000B 016A`:

- Minimum `0x000B` = 11 clock cycles = **220 ns**, consistent with the table above.
- Maximum `0x016A` = 362 clock cycles = 7.24 μs = 11 + 351. While the previous report is still being sent, a new BBO change has to queue; one report packet occupies 88 bytes on the wire (preamble 8 + packet 64 + FCS 4 + inter-frame gap 12) = 352 clock cycles.

Waveform captured inside the chip with the ILA (trigger condition `pend && tx_ready`, trigger point at sample 512):

| Sample | Event | Relative to `m_valid` |
|---|---|---|
| 502 | Last byte of the message arrives | −2 |
| 504 | `m_valid` (message parsing complete) | 0 |
| 507 | `up_valid` (order book update complete) | +3 |
| 511 | `bbo_valid` and `changed` | +7 |
| 512 | `pend` goes high and `tx_ready` = 1 (trigger point) | +8 |
| 513 | `txen` goes high | +9 |

`lat_now` at the trigger sample is 11. The table above gives the sample positions read off the waveform and noted down at the time; according to the RTL and the simulation, the `txen` register should only go high at the 2nd sample after the trigger point (514). The original waveform screenshot was not kept, so it is worth capturing it again to confirm the next time the design is run on the board.

### Computation accounts for only 5%

| Segment | Clock cycles | Time |
|---|---|---|
| FPGA computation: parse → order book → BBO → hand over to `udp_tx` | 11 | 0.22 μs |
| Send the preamble + 42 bytes of headers before the first payload bit goes onto the wire | 200 | 4.00 μs |
| Best-case total | 211 | 4.22 μs |
| Transmitter busy, waiting in the queue | up to +351 | up to +7.02 μs |

At 100 Mbps one byte takes 80 ns; the bottleneck is the line speed, not the logic.

### The same number shows up in simulation

`sim/run.sh sys` puts the whole of `top.v` into Icarus Verilog (the IPs are replaced by the stand-ins in `sim/support/xilinx_stubs.v`), feeds it the RMII waveform for 2,000 messages, and finally reads out the latency counters:

| Mode | Min | Max | Reports sent | Conflated |
|---|---|---|---|---|
| cut-through | 11 | 363 | 778 | 128 |
| store-and-forward | 83 | 1,201 | 629 | 277 |

The test data differs from the on-board run (the number of packets and the number of messages per packet are both different), so the maximum values and the store-and-forward minimum will not be exactly the same as on the board; the cut-through minimum is 11 all the same.

## cut-through vs store-and-forward

SW1 switches between them: down is cut-through (processing while receiving as soon as the header check passes), up is store-and-forward (only after the whole packet has been received and the CRC is correct is it replayed from the buffer to the downstream logic). `verify_eth.py` PASSes in both modes.

| | Min latency | Max latency | Reports sent | BBO changes conflated |
|---|---|---|---|---|
| cut-through | 11 clock cycles = 0.22 μs | 362 clock cycles = 7.24 μs | 7,880 | 1,167 |
| store-and-forward | 71 clock cycles = 1.42 μs | 1,160 clock cycles = 23.2 μs | 6,355 | 2,776 |

The minimum differs by a factor of 6.5 and the maximum by a factor of 3.2.

Breakdown of the 71-clock-cycle store-and-forward minimum: waiting for the 4 FCS bytes (16) + determining end of packet and CRC (about 4) + replaying the Mold header, length and message body from the buffer (about 40) + computation (11). The maximum occurs when one packet carries many messages: the first message has to wait until every later one has been received (4 clock cycles per byte) before replay begins.

During replay 1 byte is sent per clock cycle, 4 times faster than the network, so the BBO changes within one packet are bunched together, and therefore more reports are conflated away as well.

The price of cut-through is that the order book has already been updated before the packet's CRC has been verified. This design does not roll back in cut-through mode; the reasoning behind the trade-off is written up in [design.md](design.en.md).

## Timing optimization

No pipeline stages were added, and the latency stays at 11 clock cycles; what was done was to move unnecessary computation off the critical path and to reduce fan-out.

| | Worst full-cycle slack (WNS) | Estimated Fmax | Critical path |
|---|---|---|---|
| Before optimization | 7.004 ns | about 77 MHz | `bbo_tracker` output → price level ×100 + BASE → compare with the previous value → CE of `pend_t` (7 logic levels, 12.4 ns) |
| Change detection changed to compare price-level indices directly | 8.480 ns | about 87 MHz | `up_clear` of `book_core` → reset pins of the 2,048 bitmap registers (fan-out 2,243, routing 10.3 ns) |
| Clear signal registered for one cycle and fan-out limited | 9.538 ns | about 96 MHz | `book_core` write address → bitmap registers (routing 9.4 ns) |

The two modifications:

1. **Do not do unnecessary computation.** Originally the price level was first converted into a price (multiply by 100 and add BASE) and then compared with the previous value. If the price level is the same the price is the same, so `{present, price level, quantity}` is compared directly, and the multiplication and addition are moved to just before the report is sent, a path that is not timing-critical. The contents of the report packet are unchanged.
2. **Reduce fan-out.** `up_clear` is first registered for one cycle inside `bbo_tracker`, and `max_fanout = 50` is added so that Vivado replicates the register automatically. The price is that the bitmap is cleared 1 clock cycle later; the next message after the new-trading-day message only reaches the bitmap several tens of clock cycles later, so this affects neither the results nor the latency.

After the second modification the WNS shown in Design Runs is 8.839 ns; that is the half-cycle path in `udp_tx` that is launched on the rising edge and sent out on the falling edge (requirement 10 ns, only 0.8 ns actually used), and it is not the bottleneck. The 9.538 ns in the table is the worst of the full-cycle paths.

The system clock was not raised: the RMII reference clock is fixed at 50 MHz, so making the core logic run faster would require opening a separate clock domain and connecting it back with asynchronous FIFOs, and the previous section already showed that the bottleneck is the network, so this was not done.

Resource usage (Artix-7 100T): before adding the ILA, 4,470 LUT / 6.5 BRAM; after adding the ILA, 5,842 LUT / 7.5 BRAM.

## Control group: the same order book running in C

Machine: Intel i7-10700F, Linux. The program is in `sw/c/`; the data structures are the same as the FPGA's (a 1,024-slot order table, 1,024 price levels each for bids and asks, bitmap + summary, using `clz`/`ctz` to find the best price), and the BBO hash it outputs agrees across all three of the Python reference model, the FPGA and itself.

### Pure computation: `book_bench`

200,000 messages; `rdtsc` is used to measure the time of "update the order book + find the BBO" for each message, with the overhead of the timing itself subtracted.

| ns | `./book_bench` | `taskset -c 2 ./book_bench` |
|---|---|---|
| min | 13.8 | 13.8 |
| p50 | 19.6 | 21.0 |
| p90 | 24.1 | 28.2 |
| p99 | 83.7 | 87.8 |
| p99.9 | 162.2 | 287.9 |
| p99.99 | 1,434.6 | 3,374.7 |
| max | 25,871.4 | 19,607.2 |
| mean | 22.4 | 25.0 |

The FPGA doing the same thing (order book 3 clock cycles + BBO 4 clock cycles) takes a fixed 140 ns. The CPU's median is 7 times faster, but from p99.9 onwards it is slower than the FPGA, and the slowest message, at 26 μs, is 1,300 times its own median and 185 times the FPGA. Pinning to a CPU core did not improve the tail.

### Network to network: `udp_book`

`udp_book` uses an ordinary UDP socket to receive MoldUDP64, updates the order book, reports BBO changes over UDP, and uses `SO_TIMESTAMPING` to obtain the kernel's software timestamps, measuring "kernel receives the packet → report handed to the NIC". `verify_eth.py` on Windows is pointed at this Linux machine as the target IP, and the verification result is likewise PASS.

Blocking mode (the program sleeps while waiting for packets):

| Segment | p50 | p99 | Max |
|---|---|---|---|
| Total: kernel receives → handed to the NIC | 33.7 μs | 149 μs | 192 μs |
| Kernel receives the packet, wakes the program | 21.1 μs | 142 μs | 156 μs |
| Program computation | 0.24 μs | 1.4 μs | 17 μs |
| Kernel sends the packet | 6.5 μs | 26 μs | 85 μs |

Busy-polling mode (`./udp_book -p`; the program does not sleep and keeps asking whether there is a packet):

| Segment | p50 | p99 | Max |
|---|---|---|---|
| Total | 3.83 μs | 10.2 μs | 25.7 μs |
| Kernel receives the packet → program | 2.07 μs | 5.7 μs | 18.3 μs |
| Program computation | 0.14 μs | 0.40 μs | 0.79 μs |
| Program → NIC | 1.62 μs | 4.9 μs | 20.3 μs |

In blocking mode computation accounts for only 0.7% of the total time; the largest cost is the operating system waking the program up. Switching to busy polling makes the median nearly 9 times faster; the program stays awake the whole time, the CPU does not scale its frequency down and the order book stays in the cache, so the computation itself also drops from 0.24 to 0.14 μs.

### Putting it together

| | Median | p99 | Max | Compared with the FPGA (median / max) |
|---|---|---|---|---|
| FPGA (cut-through, no queueing) | 0.22 μs | 0.22 μs | 0.22 μs | — |
| Software: busy polling | 3.83 μs | 10.2 μs | 25.7 μs | 17× / 117× |
| Software: blocking | 33.7 μs | 149 μs | 192 μs | 153× / 870× |

Things to keep in mind when reading this table:

- **The start points differ, in the software's favor.** The software starts counting from "kernel receives the packet", so the time for the NIC to finish receiving the packet, raise the interrupt, and for the driver to process it is not counted at all; the FPGA starts counting as soon as the last byte of the message has come in off the wire.
- **The FPGA row is computation latency.** 0.22 μs is the fixed counter reading when there is no queueing (the actual time to the `txen` register is 0.24 μs, see the explanation above; the multiples are calculated using 0.22); when a report runs into the previous packet still being sent, it has to wait up to another 7 μs (see the table above), which is a limitation of the 100 Mbps line.
- **The software works in units of packets.** A report is sent only once after a whole packet has been processed, which makes it inherently store-and-forward, and of the multiple BBO changes within one packet only the last is kept: the software conflated 5,358 times, versus 1,167 times for FPGA cut-through.
- **The software still has room for improvement.** The remaining 3.8 μs is almost entirely the Linux network stack; kernel bypass (DPDK, ef_vi and the like) can usually achieve 1–2 μs, and it was not done here.

## Where the numbers come from

- The seven-segment display, the LEDs, and the output of `verify_eth.py` and `book_bench` are numbers that were read directly.
- For the timing reports, the resource usage, the store-and-forward report and conflation counts, and the two `udp_book` tables, the raw data were the Vivado and terminal screens, and what is recorded here are the numbers copied down at the time; for `udp_book` only the three columns p50, p99 and max were kept.
- The section "The same number shows up in simulation" was actually produced by running `sim/run.sh` while tidying up the repo.
