# 05 - Clocking And CDC

## Purpose

Most difficult RAH app bugs are clock-domain bugs. This document defines the safe clocking model.

## Clock Domains In This Design

Typical clocks:

```text
rx_pixel_clk     RAH input packet side
tx_pixel_clk     RAH output packet formatter side
tx_vga_clk       video pattern timing for MIPI TX
system_clk       user app / logic analyzer sample clock
mipi_rx_cal_clk  MIPI calibration only, not a general system clock
```

## Rule

Keep RAH infrastructure in its natural RAH clock domains. Cross only clean app-level packets into your app clock.

## What Not To Do

- Do not use `mipi_rx_cal_clk` as the app system clock.
- Do not randomly move generated FIFOs to `system_clk`.
- Do not sample a 48-bit packet across clock domains without a handshake.
- Do not cross a one-cycle pulse without stretching or handshaking.
- Do not rely on lab success if Efinity says setup timing fails.

## Safe CDC Options

### Option A: Same Clock Domain

Use if your app can run at `rx_pixel_clk`.

Pros:

- Simple.
- No app-level CDC bridge.

Cons:

- App sample clock is tied to RAH RX clock.
- Not suitable when you need a separate 100 MHz sample clock.

### Option B: Stable-Payload Toggle

Use for low-throughput command/control traffic.

Pattern:

```text
source captures payload
source toggles req
destination synchronizes req
destination latches payload after req sync
destination toggles ack
source synchronizes ack
source may send next payload
```

Requirements:

- Payload must stay stable until ack returns.
- Only one packet is in flight.
- Backpressure must include any currently accepted send pulse.

This repo's OpenLogicBit bridge uses this style.

### Option C: Async FIFO

Use for higher-throughput streams when timing can close.

Requirements:

- FIFO IP must be configured correctly.
- Reset must be synchronized or supported by the FIFO IP.
- Width and data count widths must match.
- Timing constraints must cover both clocks.

## Response Bridge Lesson Learned

Observed bug:

- Control ACKs worked.
- Bulk read hung after `CMD_READ_START`.

Root cause:

- The app emitted back-to-back `send_data` pulses.
- The top bridge accepted one packet and dropped the next because backpressure did not include the current `send_data` pulse.

Fix:

```verilog
assign app_wr_fifo_full = bridge_pending | app_send_data;
```

Lesson:

- Registered pulses are visible to surrounding logic one cycle later.
- Backpressure must account for the cycle in which a pulse is being accepted.

## Timing Closure

For a 100 MHz app clock:

- Final RAM enables should come from registered controls.
- Avoid wide subtraction/comparison in memory enable paths.
- Avoid high-fanout combinational status signals in live capture paths.
- Pipeline packet decode if it touches capture control.
- Register output data before sending to RAH.

## Assignment

For any new app with a separate `system_clk`, draw the CDC map before writing RTL.

Acceptance criteria:

- Every signal crossing clock domains has a named crossing method.
- Multi-bit payloads use FIFO or stable-payload handshake.
- Single-cycle pulses are not crossed directly.
- Reset behavior is defined per clock domain.

