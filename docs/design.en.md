> English translation of [design.md](design.md).

# Final System Design

This document describes the Ethernet market-data system in the top-level `rtl/` directory: MoldUDP64 / ITCH 5.0 market data enters the FPGA over 100 Mbps RMII and updates a hardware order book; whenever the best bid/offer (BBO) changes, it is reported in a UDP packet. The board is a Nexys A7-100T (the PHY is a LAN8720A), and everything is written in Verilog.

Related documents: latency figures and the software baseline in [latency.en.md](latency.en.md); environment and board bring-up steps in [setup.md (Chinese)](setup.md); evolution and debugging log in [stages/d_ethernet_milestones/README.md (Chinese)](../stages/d_ethernet_milestones/README.md).

## 1. Architecture

```text
 ETH_CRSDV / ETH_RXD[1:0]                      (registered once on the rising edge of clk50)
        │
        ▼
   rmii_rx            dibit → byte; detects preamble / SFD / end of frame
        │ data, valid, sof, eof
        ▼
   udp_rx             checks MAC / IPv4 / UDP headers, outputs payload as it arrives; gives pkt_good / pkt_bad at end of frame
        │ pay_data, pay_valid, pay_first
        ├──────────────────────────────┐
        │ SW1 = 0: cut-through         ▼ SW1 = 1: store-and-forward
        │                          saf_buffer   replays only after the whole packet is received and the CRC is correct
        ▼◄─────────────────────────────┘
   feed_data / feed_valid / feed_first / feed_ts
        │
        ▼
   mold_itch_rx   [2]   last byte → m_valid
        ▼
   book_core      [3]   m_valid → up_valid (outputs up_clear instead on System Event "O")
        ▼
   bbo_tracker    [4]   up_valid → bbo_valid ───► bbo_hash ───► seven-segment display (SW0 = 0)
        ▼
   top: change detection + single-slot conflation (pend) + latency counter (lat_min / lat_max → seven-segment, SW0 = 1)
        ▼
   udp_tx               fixed header + 22-byte report + FCS
        ▼
   falling-edge output registers ───► ETH_TXEN / ETH_TXD[1:0]

 clk_wiz_0: 100 MHz → clk50 ──► all logic; also driven out through an ODDR to ETH_REFCLK for the PHY
```

The numbers in square brackets are the fixed number of clock cycles for each stage (50 MHz, one cycle is 20 ns).

### How latency is calculated

The measurement starts when "the last byte of the ITCH message that caused the BBO change arrives" and ends when TXEN goes high. The design-time breakdown is mold_itch_rx 2 + book_core 3 + bbo_tracker 4 + top 2 + udp_tx 1; the minimum value measured by the on-board counter (`lat_now = cyc + 1 - pend_t`, sampled in the cycle where `pend && tx_ready`) is 11 cycles = 220 ns. The numbers quoted in [latency.en.md](latency.en.md) and in this document are all readings of this counter.

Checking the RTL against the system simulation run by `sim/run.sh sys`, the stage-by-stage relationship is as follows:

| Segment | Cycles |
|---|---|
| Last byte (`feed_valid`) → `m_valid` | 2 |
| `m_valid` → `up_valid` | 3 |
| `up_valid` → `bbo_valid` | 4 |
| `bbo_valid` (and `changed`) → `pend` | 1 |
| `pend` → `udp_tx` leaves IDLE → `txen` register goes high | 2 |

In other words, the counter's "+1" assumes that TXEN goes high in the cycle right after `udp_tx` takes over, but `udp_tx` actually enters the PRE state first and only sets `txen` to 1 one cycle later, so the `txen` register goes high on the 12th cycle (the sum of the five segments above), and `ETH_TXEN` at the pin is another half cycle later (falling-edge output). The counter reading is 1 cycle less than the actual value; this is an error in the measurement definition and does not affect comparisons between modes.

## 2. Module Descriptions

### 2.1 `rtl/eth/rmii_rx.v`: RMII receive

- 100 Mbps RMII delivers 2 bits (a dibit) per 50 MHz clock cycle, LSB first; they must be reassembled into bytes and the start and end of the frame located. Three states: IDLE → PRE → DATA. IDLE waits for `crs_dv` to be 1 and the dibit to be `01` (preamble); in PRE, seeing `11` (the last dibit of the SFD 0xD5) enters DATA; in DATA, every 4 dibits are shifted into a shift register from the left to form one byte, output on `data / valid`, with the first byte carrying `sof`.
- End-of-frame detection: at the end of a frame CRS_DV toggles at 25 MHz, so the frame is only considered finished after "CRS_DV = 0 for two consecutive cycles", at which point `eof` is output.

### 2.2 `rtl/eth/udp_rx.v`: header check and cut-through output

- CRC32: reflected polynomial 0xEDB88320, initial value FFFFFFFF, one cycle per byte. The data is computed together with the FCS, and the residue of a correct frame is always `0xDEBB20E3`, so there is no need to extract the FCS separately for comparison.
- Header check (byte numbers counted from after the SFD), compared byte by byte and accumulated in `hdr_ok`:

| byte | Condition |
|---|---|
| 0–5 | Destination MAC = `02:00:00:00:00:02` |
| 12–13 | EtherType = 0x0800 (IPv4) |
| 14 | 0x45 (IPv4, 20-byte header) |
| 20–21 | `(byte20 & 0x3F) == 0` and byte21 = 0 (not a fragment) |
| 23 | Protocol = 17 (UDP) |
| 30–33 | Destination IP = 192.168.1.250 |
| 36–37 | Destination port = 5000 |
| 38–39 | UDP length; payload length = length − 8 |

- Cut-through: from byte 42 onward, as long as the header check has passed, `pay_data / pay_valid / pay_first` are output immediately without waiting for the FCS. The end of the payload is determined by the UDP length, so zero padding and the FCS are not treated as data.
- At end of frame (only for packets whose headers match): length ≥ 64 and correct CRC residue → `pkt_good`, otherwise `pkt_bad`; `good_count / bad_count / total_count` are also maintained.
- The source address is not checked, and the IP / UDP checksums are not verified.

### 2.3 `rtl/eth/saf_buffer.v`: store-and-forward buffer

- Problem: provide a baseline mode that "processes only after the whole packet is received and the CRC is correct", used to measure how much latency cut-through saves.
- Approach: a 41-bit × 2,048 BRAM, each entry storing `{first, data, ts}` (`ts` is the `cyc` value when that byte arrived, carried out together on replay so that latency can be counted from "network arrival"). Three pointers: `wp` for writing, `cp` for the end of committed data, `rp` for reading.
  - `pkt_good`: `cp <= wp` (commit, the whole packet is released for reading)
  - `pkt_bad`: `wp <= cp` (rollback, the whole packet is discarded)
  - The read side sends 1 byte every cycle whenever `rp != cp`, 4 times faster than the network (1 byte per 4 cycles).

### 2.4 `rtl/itch/mold_itch_rx.v`: MoldUDP64 + ITCH parsing

- MoldUDP64 header: receives Session (10 bytes), Sequence Number (8), Message Count (2).
  - Session differs from the previous packet → treated as a new Session; the sequence number restarts and it is not counted as a gap (the first packet after power-up also takes this path).
  - Same Session but Sequence ≠ `next_seq` → `gap_count + 1`. It is only counted; nothing is dropped and no retransmission is requested.
  - Every packet updates `next_seq` to Sequence + Count.
  - Count = 0 (heartbeat) or 0xFFFF (end of Session): no messages are parsed.
- Message blocks: 2-byte length + ITCH message, repeated Count times. Supported message subset:

| Type | Length | Extracted fields (offset within message) |
|---|---|---|
| A (Add Order) | 36 | order reference 11–18, side 19, shares 20–23, price 32–35 |
| E (Order Executed) | 31 | order reference 11–18, shares 19–22 |
| X (Order Cancel) | 23 | order reference 11–18, shares 19–22 |
| D (Order Delete) | 19 | order reference 11–18 |
| S (System Event) | 12 | event code 11 (output on `m_side`) |

- Length does not match the type → `len_err + 1`, and that message is not output. `m_valid` is output a fixed 2 cycles after the last byte of the message.

### 2.5 `rtl/book/book_core.v`: order book (3 pipeline stages)

- Three BRAM tables, 1,024 entries each:
  - Order table `ord_mem`: 43 bits `{side, lvl, shares}`, indexed by the low 10 bits of the order reference.
  - Bid and ask price-level tables `bid_mem / ask_mem`: 48 bits `{epoch, qty}`, indexed by price-level number.
- Price-level number = (price − BASE) / 100, BASE = 950000 ($95.0000); the division is replaced by multiplying by 656 and shifting right by 16 bits.
- Stage 1 reads the order table; stage 2 determines the side, price level and quantity this message acts on (A uses the values in the message and writes the order; E / X subtract the shares in the message; D subtracts all remaining shares of that order) and reads the price-level table at the same time; stage 3 computes the new price-level quantity, writes it back, and outputs `up_valid / up_side / up_lvl / up_qty`.
- Epoch version tag (clear in one cycle): clearing 1,024 entries one by one takes 1,024 cycles, while a new Add may arrive within a few dozen cycles after a System Event. Instead, each entry carries a 16-bit version number, and on read an entry whose version differs from the current `epoch` is treated as 0; clearing = `epoch + 1`, which takes only 1 cycle regardless of the table size. `epoch` is initialized to 1, and the BRAM initial value of 0 means "never written".
- The order table is not cleared: a new trading day only references new orders, and an Add overwrites the old contents.

### 2.6 `rtl/book/bbo_tracker.v`: best bid/offer (fixed 4 cycles)

- Problem: after every price-level quantity change, find "the highest bid level with quantity" and "the lowest ask level with quantity" within a fixed time.
- Approach: one 1,024-bit bitmap (registers) for each side, where a 1 bit means that price level has quantity. Two-level priority encoder: first split the 1,024 bits into 32 groups, OR each group into 1 bit, and find the highest (bid) / lowest (ask) non-zero group; the next stage then finds the position within that group's 32 bits. Quantities are stored separately in two duplicated BRAMs (`bid_q / ask_q`) and read out using the price-level number that was found.
- For a side with no resting orders, `has_*` = 0 and the price level and quantity are output as 0.
- Clearing: `up_clear` is first registered once to become `clr_r` (`max_fanout = 50`, letting Vivado replicate the register automatically) and then clears the bitmaps; see 6.4 for the reason. The duplicated quantity tables are not cleared, because after the bitmaps are cleared they will not be read, and they are written first when a level has quantity again.

### 2.7 `rtl/book/bbo_hash.v`: BBO hash

On every `bbo_valid` (once per A / E / X / D message, whether or not the BBO changed), the BBO is encoded into 14 bytes (format in 3.3) and fed into the CRC32 one byte per cycle, 14 cycles in total. The seven-segment display shows `~crc`, which equals the result of `zlib.crc32` over the same byte string on the Python side, and is used to confirm at a glance that the whole run of market-data processing is correct. On `clear` the CRC returns to its initial value.

### 2.8 `rtl/top.v`: change detection, conflation, latency counter

- Change detection: compares the 86-bit `{has_bid, bid_lvl, bid_qty, has_ask, ask_lvl, ask_qty}` with the previous value. `seq` increments by 1 on every `bbo_valid`, so the sequence number in a report equals "the number of the market-data message since reset".
- Single-slot conflation: there is only one pending slot, `pend` + `pend_bbo / pend_seq / pend_t`. While `udp_tx` is busy, a new BBO change directly overwrites the old value that has not yet been sent, and `conflated` is incremented by 1; when `pend && tx_ready`, it is handed to `udp_tx`.
- The price conversion (`BASE + lvl × 100`) and the XOR check byte are computed combinationally from `pend_bbo` just before sending, not on the change-detection path.
- Latency counter: `cyc` is a 32-bit free-running counter. Each byte entering `mold_itch_rx` carries a timestamp `feed_ts` (for cut-through, the current `cyc`; for store-and-forward, the `cyc` stored in the BRAM when that byte arrived from the network, so it includes the buffering wait), which is delayed by 2 cycles to align with `m_valid` and become `t_msg`; on a BBO change it is recorded in `pend_t` (updated to the newer message when conflated); when `udp_tx` takes over, the 16-bit `lat_min / lat_max` are updated.
- PHY reset: after `locked`, another 2^20 cycles (about 21 ms) are counted before `ETH_RSTN` is released.

### 2.9 `rtl/eth/udp_tx.v`: UDP transmit

- The report length and addresses are all fixed, so the entire 42-byte header (Ethernet 14 + IPv4 20 + UDP 8) is constant. The IPv4 header checksum is computed at synthesis time with a constant function and uses no run-time logic; the UDP checksum is filled with 0 (not checked).
- State machine IDLE → PRE (7 × 0x55 + 0xD5) → BODY (64 bytes, CRC32 computed while sending) → FCS (4 bytes, inverted and sent low byte first) → GAP (inter-frame gap of 12 bytes = 48 cycles). `s_ready` is 1 only in IDLE.
- One transmission occupies the line for 8 + 64 + 4 + 12 = 88 bytes = 352 cycles (7.04 μs); during this time new BBO changes can only queue or be conflated.
- Falling-edge output registers: `udp_tx` generates `txen / txd` on the rising edge, and `top.v` then drives them to the pins through registers clocked on `negedge clk50`. The PHY samples on the rising edge of REFCLK, and the data changes exactly midway between two rising edges, about 10 ns on either side, avoiding hold violations.

## 3. Data Formats

Everything is big-endian.

### 3.1 MoldUDP64 (PC → FPGA, payload of UDP destination port 5000)

| Offset | Length | Field |
|---|---|---|
| 0 | 10 | Session |
| 10 | 8 | Sequence Number (sequence number of the first message in this packet) |
| 18 | 2 | Message Count |
| 20 | 2 | Length of message 1 |
| 22 | n | ITCH message 1 |
| … | … | Length + message, repeated Count times |

### 3.2 BBO report (FPGA → PC, UDP 5000 → 6000)

The whole frame is 64 bytes + FCS; offsets are counted from the destination MAC.

| Frame offset | Payload offset | Length | Contents |
|---|---|---|---|
| 0–5 | | 6 | Destination MAC (`PC_MAC` in `top.v`) |
| 6–11 | | 6 | Source MAC `02:00:00:00:00:02` |
| 12–13 | | 2 | 0x0800 |
| 14–33 | | 20 | IPv4: `45 00`, total length 50, ID 0, `40 00` (DF), TTL 64, protocol 17, checksum, source 192.168.1.250, destination (`PC_IP`) |
| 34–41 | | 8 | UDP: source port 5000, destination port 6000, length 30, checksum 0 |
| 42 | 0 | 1 | `0x5B` |
| 43–46 | 1–4 | 4 | seq (u32, the number of the market-data message since reset, starting from 1) |
| 47–50 | 5–8 | 4 | bid_px = BASE + price level × 100; 0 when there are no bids |
| 51–54 | 9–12 | 4 | bid_qty |
| 55–58 | 13–16 | 4 | ask_px; 0 when there are no asks |
| 59–62 | 17–20 | 4 | ask_qty |
| 63 | 21 | 1 | XOR of the 20 bytes at payload offsets 1–20 |

The price unit is $0.0001. The payload has the same format as the 22-byte BBO report of the stage C UART version.

### 3.3 BBO hash record (14 bytes, used only inside the FPGA and by the Python reference model)

| Offset | Length | Field |
|---|---|---|
| 0 | 1 | has_bid (0 / 1) |
| 1 | 2 | bid_lvl (10-bit price-level number) |
| 3 | 4 | bid_qty |
| 7 | 1 | has_ask |
| 8 | 2 | ask_lvl |
| 10 | 4 | ask_qty (on the Python side the whole record is `struct.pack(">BHIBHI", ...)`) |

## 4. Reset Semantics (System Event "O")

When an `S` message with event code `O` (Start of Messages) is received:

- `book_core`: `epoch + 1`, and `up_clear` is output 3 cycles later (same timing as `up_valid`).
- `bbo_tracker` clears the bitmaps; `bbo_hash` returns to its initial value.
- `top.v`: `seq`, `last_bbo` and `lat_min / lat_max` are reset, so the hash and latency statistics of each `verify_eth.py` run are independent.
- The `S` message itself does not produce `up_valid / bbo_valid` and does not consume a BBO sequence number.
- Not cleared (reset only by reprogramming the bitstream): `tx_count`, `conflated`, `msg_count`, `gap_count`, `s_seen`, `clr_seen`.

Combined with the MoldUDP64 Session check (2.4), the PC can run tests back to back without reprogramming by using a new Session for each test and sending an `S` + `O` message first.

## 5. Switches and Display

| Element | Meaning |
|---|---|
| SW0 = 0 | Seven-segment display shows the BBO hash (8 hex digits, `~crc`) |
| SW0 = 1 | Left 4 digits of the seven-segment display = `lat_min`, right 4 digits = `lat_max` (clock cycles, hexadecimal). Right after programming, before any packet has been sent, it reads `FFFF 0000` |
| SW1 = 0 | cut-through: process while receiving |
| SW1 = 1 | store-and-forward: process only after the whole packet is received and the CRC is correct. May only be switched between two tests, not flipped in the middle of a packet |
| LED15–8 | `tx_count[7:0]`: number of report packets sent (low 8 bits) |
| LED7–4 | `clr_seen`: number of times `up_clear` has fired |
| LED3–0 | `s_seen`: number of S messages received |

Each of the two switches goes through a two-stage synchronizer. The decimal point DP is always off.

## 6. Engineering Trade-offs

### 6.1 The risk of cut-through

Cut-through has already updated the order book before the FCS has been verified, and the action cannot be undone on a CRC error. Store-and-forward is absolutely safe, but every message has to wait additionally for the remaining bytes of the whole packet, the FCS, the CRC decision and the replay, and during replay the BBO changes are bunched together, so more reports are conflated (see [latency.en.md](latency.en.md) for measured figures). This design uses cut-through by default: bit errors are extremely rare on a normal link, and a very small risk is traded for a several-fold difference in latency. Should one occur, the practical recovery method is to detect it through a sequence-number gap and then request retransmission from the exchange; this project only goes as far as counting (`bad_count`, `gap_count`) and does not implement retransmission.

### 6.2 Why reports are conflated

One report packet occupies the line for 352 cycles, while market data can arrive at 1 byte every 4 cycles and BBO changes may come faster than they can be sent out. With a queue, what gets sent while busy would be an increasingly stale BBO; single-slot overwrite guarantees that what is sent is always the latest state. Reports carry a sequence number, so the PC can still verify every report it receives one by one (requiring only that the sequence number increases), and the number of reports conflated away can also be worked out.

### 6.3 Single clock, no CDC

RMII specifies a 50 MHz reference clock; the PHY has no clock of its own and is supplied by the FPGA through an ODDR. Receive, parsing, order book and transmit all run on the same `clk50`, no asynchronous FIFOs or handshakes are needed between modules, and latency can be calculated directly in clock cycles. Making the core logic run faster would require opening another clock domain and adding asynchronous FIFOs, and the bulk of the latency is in network transmission rather than computation, so this was not done.

### 6.4 Two rounds of timing optimization

Neither added pipeline stages; latency stays unchanged.

| Step | Critical path at the time | Worst full-cycle slack | Estimated Fmax |
|---|---|---|---|
| Before optimization | `bbo_tracker` output → multiply by 100 and add BASE → compare → CE of `pend_t` (7 logic levels) | 7.004 ns | about 77 MHz |
| 1. Change detection compares price-level numbers instead | `up_clear` → reset of the bitmaps' 2,048 registers (0 logic levels, fan-out 2,243, routing 10.3 ns) | 8.480 ns | about 87 MHz |
| 2. Clear signal registered once with limited fan-out | `book_core` price-level address → bitmap | 9.538 ns | about 96 MHz |

1. The same price level means the same price, and when there are no resting orders both the price level and the quantity are output as 0, so directly comparing `{present, price level, quantity}` is equivalent to comparing `{price, quantity}`; the multiply-add is moved to the non-critical path just before sending.
2. `max_fanout = 50` is added to `clr_r`, letting the tool replicate the register and place each copy next to its loads. The cost is that the bitmaps are cleared 1 cycle later; after a System Event the next message reaches the bitmaps about 84 cycles later at the earliest, so functionality is not affected.

After the second step, the WNS shown in Design Runs is 8.839 ns; that is the half-cycle path from the rising edge of `txen / txd` to the falling-edge output registers (requirement 10 ns, actual less than 1 ns), which is not the bottleneck and cannot be used to compute Fmax.

Principles: first ask whether some computation does not actually need to be done on this path, and only then consider cutting a pipeline stage; a slow path limits the whole clock just the same even if it is not on the main path from market data to report; when reading a timing report, first identify the half-cycle paths. The system clock is 50 MHz throughout; what is improved here is only the margin.

### 6.5 Discussed but not done

- Sending the header early: start sending the preamble and fixed header while the computation is in progress (after TXEN goes high it takes 200 cycles before the first payload bit is sent).
- Limiting the fan-out of `up_lvl`, or splitting the bitmaps into smaller pieces; moving the core logic to a faster clock domain.
- Whether to build a separate version without the ILA has not yet been decided.

## 7. Known Limitations

- Only a single instrument is handled: Stock Locate is not examined, and the stock symbol is not compared.
- The price-level table has 1,024 entries: starting at $95.0000, $0.01 per tick; prices outside the range are not checked.
- The order table is indexed by the low 10 bits of the order reference, and collisions are not handled.
- `epoch` is 16 bits and wraps around after 65,536 resets.
- ARP is not answered (a static ARP entry must be configured on the PC, see [setup.md (Chinese)](setup.md)); IP / UDP checksums are not verified and the source address is not checked; the transmitted UDP checksum is 0.
- Sequence-number gaps are only counted and no retransmission request is issued; `gap_count`, `bad_count`, `len_err` and `conflated` are currently not connected to LEDs and can only be observed in simulation or the ILA.
- The PC's MAC and IP are hard-coded in `rtl/top.v` (`PC_MAC`, `PC_IP`); changing computers requires editing the code and re-synthesizing.
- `top.v` still instantiates `ila_0` and the debug LED counters, so that IP is required for synthesis.
- The latency counter reading is 1 cycle less than the time at which the `txen` register actually goes high (see Section 1). The XDC has no I/O delay constraints.
