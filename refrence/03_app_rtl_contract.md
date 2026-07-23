# 03 - App RTL Contract

## Purpose

This document defines the minimal RTL interface a RAH app should expose.

## Recommended App Port Shape

```verilog
module my_rah_app #(
    parameter RAH_PACKET_WIDTH = 48
) (
    input                         clk,
    input                         rst,

    input                         data_queue_empty,
    input                         data_queue_almost_empty,
    input  [RAH_PACKET_WIDTH-1:0] data_frame,
    output reg                    request_data,

    input                         wr_fifo_full,
    output reg [RAH_PACKET_WIDTH-1:0] resp_frame,
    output reg                    send_data
);
```

Optional app-specific ports:

```verilog
input  [N-1:0] sample_i,
output         capture_active_o,
output         error_o
```

## Input Command Contract

`data_queue_empty`

- From `rah_decoder`.
- High means no command packet is available for this app.

`request_data`

- Assert for one app clock cycle to pop one command packet.
- After the decoder latency, `data_frame` contains the command.
- In this repo's current pattern, the app waits a few cycles before latching `data_frame`.

`data_frame`

- The 48-bit app payload from the host.
- Your command processor decodes this.

## Output Response Contract

`wr_fifo_full`

- Backpressure from the outgoing path.
- Do not assert `send_data` when this is high.

`resp_frame`

- 48-bit response payload.
- Must be stable when `send_data` is asserted.

`send_data`

- Assert for one app clock cycle to enqueue one response packet.

## Minimal Command FSM

Suggested states:

```text
IDLE
WAIT0
WAIT1
LATCH
EXECUTE
```

Reason:

- `request_data` is a pop request, not a magic combinational read.
- Give the decoder/FIFO path enough cycles before latching `data_frame`.

## Minimal Response Logic

Use separate control and stream slots:

```text
ctrl_frame_q, ctrl_valid_q
stream_frame_q, stream_valid_q
```

Priority:

1. Control responses.
2. Stream/data responses.

Reason:

- Host commands should still receive ACK/ERROR even if a data stream is active.

## Fixed Guarantees

Your app must guarantee:

- No response packet is overwritten before being accepted.
- Control ACK/ERROR packets are never lost.
- `request_data` is not asserted repeatedly unless you can accept repeated commands.
- `send_data` pulses are one cycle wide.
- Reset returns the command FSM, stream FSM, and status counters to known values.

## Common Mistakes

- Treating `data_frame` as valid in the same cycle as `request_data`.
- Ignoring `wr_fifo_full`.
- Building a response path that can send two pulses while the bridge can accept one.
- Combining command decode, memory control, and response generation into one long timing path.
- Letting reset leave stale `send_data` high.

## Assignment

Implement a dummy app with:

- `CMD_INFO`
- `CMD_RESET`
- `CMD_STATUS`
- `CMD_ECHO`

Acceptance criteria:

- Host can send `CMD_ECHO` and receive the same 32-bit value.
- `CMD_RESET` clears counters.
- `CMD_STATUS` reports command count.
- No command times out after 100 repeated transactions.

