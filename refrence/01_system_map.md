# 01 - System Map

## Purpose

This document explains where a new RAH app fits in the FPGA and host software stack.

## High-Level Dataflow

Host command path:

```text
host Python/C tool
  -> RAH service / librah
  -> MIPI RX into FPGA
  -> data_aligner
  -> rah_decoder
  -> app command FIFO/interface
  -> your app command processor
```

FPGA response path:

```text
your app response/stream producer
  -> RAH encoder input interface
  -> rah_encoder
  -> MIPI TX out of FPGA
  -> RAH service / librah
  -> host Python/C tool
```

## Important Existing Modules

`data_aligner`

- Receives raw MIPI RX words.
- Aligns the incoming RAH packet stream.
- Produces aligned 48-bit words for `rah_decoder`.

`rah_decoder`

- Parses host-to-FPGA RAH frames.
- Routes packets by app id.
- Provides one command FIFO per app.
- The app requests a packet with `request_data[app_id]`.

`rah_encoder`

- Accepts response packets from apps.
- Buffers outgoing packets.
- Chooses which app to transmit.
- Wraps app payloads in RAH output framing.

`rah_meta_app`

- App 0.
- Handles basic RAH metadata/version/config style requests.
- Leave this in place unless you are intentionally redesigning the whole RAH environment.

`your_app`

- Owns your app-specific command protocol.
- Owns capture, processing, buffering, and readout behavior.
- Must respect RAH input and output valid/ready behavior.

## App Indexing

Current app id macros are in:

```text
effinity files/rtl/rah_var_defs.vh
```

Current definitions:

```verilog
`define TOTAL_APPS 1
`define OPENLOGICBIT 1
```

The top-level uses:

```verilog
parameter TOTAL_APPS = `TOTAL_APPS + 1;
```

The `+ 1` accounts for app 0, the RAH metadata app.

For a second user app, you would add another macro, increase `TOTAL_APPS`, and wire the new app at a free index.

Example:

```verilog
`define TOTAL_APPS 2
`define OPENLOGICBIT 1
`define MY_NEW_APP 2
```

## Fixed Requirements

- Keep app 0 reserved for `rah_meta_app`.
- Keep RAH packet width consistent across decoder, encoder, app, and host software.
- Do not drive the same app response slot from more than one RTL block.
- Do not allow a user app to send when the encoder-side FIFO/backpressure says full.
- Do not consume an input command until your app is ready to store or process it.

## Design Questions

- Is your app command-driven, streaming, or both?
- Does your app need a clock separate from `rx_pixel_clk`?
- How many response packets can your app produce per command?
- Can the host read fast enough, or do you need internal buffering?
- What happens if the host sends a new command during a long readout?

