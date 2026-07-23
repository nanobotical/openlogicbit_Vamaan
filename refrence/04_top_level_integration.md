# 04 - Top-Level Integration

## Purpose

This document explains how to wire a new app into `top.v`.

## Step 1: Add App Macro

Edit:

```text
effinity files/rtl/rah_var_defs.vh
```

Example:

```verilog
`define TOTAL_APPS 2
`define OPENLOGICBIT 1
`define MY_APP 2
```

Remember:

- App 0 is `rah_meta_app`.
- User app ids start at 1.
- `TOTAL_APPS` in `top.v` is usually macro total plus metadata app.

## Step 2: Use RAH Bus Macros

Existing helpers:

```verilog
`define GET_DATA_RAH(a) rd_data[a * RAH_PACKET_WIDTH +: RAH_PACKET_WIDTH]
`define SET_DATA_RAH(a) wr_data[a * RAH_PACKET_WIDTH +: RAH_PACKET_WIDTH]
```

For app `MY_APP`:

```verilog
.data_frame(`GET_DATA_RAH(`MY_APP))
assign `SET_DATA_RAH(`MY_APP) = my_app_resp_frame;
```

## Step 3: Wire Command Side

If your app is in the same clock domain as `rah_decoder` read clock:

```verilog
assign request_data[`MY_APP] = my_app_request_data;

my_app u_my_app (
    .clk(rx_pixel_clk),
    .rst(app_reset),
    .data_queue_empty(data_queue_empty[`MY_APP]),
    .data_queue_almost_empty(data_queue_almost_empty[`MY_APP]),
    .data_frame(`GET_DATA_RAH(`MY_APP)),
    .request_data(my_app_request_data),
    ...
);
```

If your app runs in a different clock domain, do not connect the FIFO outputs directly. Add a CDC bridge.

## Step 4: Wire Response Side

Same clock as `rah_encoder.wr_clk`:

```verilog
assign `SET_DATA_RAH(`MY_APP) = my_app_resp_frame;
assign write_apps_data[`MY_APP] = my_app_send_data;
```

Different app clock:

- Cross responses from app clock into `rah_encoder.wr_clk`.
- Apply backpressure into the app clock domain.
- Do not drop pulses.

## Step 5: Update Efinity Project

If you add a new RTL file, add it to the Efinity project file:

```text
effinity files/rah.xml
```

Make sure the file path matches the actual location under `effinity files/`.

## Current OpenLogicBit Pattern

Current design:

- RAH decoder/encoder command side is kept on `rx_pixel_clk`.
- OpenLogicBit app logic runs on `system_clk`.
- Top-level bridges commands and responses with stable-payload toggles.

This avoids moving generated RAH FIFOs into the 100 MHz app domain.

## Common Mistakes

- Forgetting to increase `TOTAL_APPS`.
- Reusing an app id already owned by another app.
- Driving `write_apps_data[app]` from multiple blocks.
- Leaving an app's `request_data` unassigned.
- Adding files to disk but not to `rah.xml`.
- Connecting an app directly across clock domains.

## Assignment

Integrate a dummy app into `top.v`.

Acceptance criteria:

- App 0 still responds with version info.
- New app responds to `CMD_INFO`.
- No stale response from one app is accepted as another app's response.
- Efinity elaboration has no black-box app module.

