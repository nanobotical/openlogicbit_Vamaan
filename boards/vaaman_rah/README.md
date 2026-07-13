# Vaaman RAH Logic Analyzer

This target adds an 8-channel Vaaman logic analyzer app to the RAH design.
The FPGA side captures the 8 `logic_i` pins into block RAM and sends samples
to the CPU through RAH packets. The CPU tool writes a VCD file, which PulseView
can open directly.

## Files

* `RAH-BIT/rtl/openlogicbit_rah_app.v` - 8-channel capture app.
* `RAH-BIT/rtl/top.v` - RAH top with the OpenLogicBit app connected as app id 1.
* `tools/rah_olb_capture.py` - CPU capture utility that exports VCD.

The default capture depth is 262144 samples at 8 bits. To push deeper, increase
`SAMPLE_DEPTH` and `SAMPLE_DEPTH_W` in the `openlogicbit_rah_app` instance and
let Efinity confirm whether the design still fits.

## FPGA Wiring

The RAH top has this capture port:

```verilog
input [7:0] logic_i
```

The pinout is represented in `RAH-BIT/rah.peri.xml`:

| Channel | Port | FPGA pin | GPIO | Header pin |
| --- | --- | --- | --- | --- |
| 0 | `logic_i[0]` | M18 | GPIOL_18 | 35 |
| 1 | `logic_i[1]` | L18 | GPIOL_20 | 33 |
| 2 | `logic_i[2]` | L15 | GPIOL_17 | 31 |
| 3 | `logic_i[3]` | E09 | GPIOR_168 | 29 |
| 4 | `logic_i[4]` | K16 | GPIOL_62 | 36 |
| 5 | `logic_i[5]` | K17 | GPIOL_66 | 34 |
| 6 | `logic_i[6]` | L17 | GPIOL_24 | 32 |
| 7 | `logic_i[7]` | T08 | GPIOR_187 | 30 |

The analyzer inputs are configured with weak pull-downs so disconnected
channels default low. If you remove those pulls or use a different project
constraint file, unconnected FPGA inputs can float high or toggle.

## CPU Capture

Enable FPGA communication and make sure `rah-service`/`librah` are installed on
Vaaman. Then run:

```sh
python3 tools/rah_olb_capture.py --sample-rate 10000000 --samples 0 -o capture.vcd
```

`--samples 0` means use the maximum depth reported by the FPGA. Open
`capture.vcd` in PulseView using `File -> Open`.

The tool assumes the RAH app id is 1. Override it with `--app-id` if you change
`RAH-BIT/rtl/rah_var_defs.vh`.

## RAH Packet Protocol

Commands are 48-bit packets:

```text
byte0 command
byte1 argument or zero
byte2..byte5 big-endian value
```

Supported commands:

* `0x01` - info, returns channel count and maximum sample depth.
* `0x10` - set sample divider. Sample period is `(divider + 1) / fpga_clock`.
* `0x11` - set requested sample count. Zero means maximum depth.
* `0x20` - arm capture.
* `0x21` - abort capture.
* `0x30` - status.
* `0x40` - read next captured sample.
* `0x41` - start bulk sample readout. The FPGA ACKs once, then streams the
  remaining captured samples as `0xa0` packets.

Sample responses are `0xa0` followed by a 40-bit sample field. The 8 captured
channels are in bits 0 through 7.
