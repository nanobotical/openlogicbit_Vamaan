# open-logic-bit
*Open-source Logic Analyzer gateware for various FPGA dev boards/replacement gateware for commercially available logic analyzers.*

Github: [https://github.com/ultraembedded/openlogicbit](https://github.com/ultraembedded/openlogicbit)

![Demo-uart](docs/pulseview_uart.png)

## Aims
A logic analyzer project which aims to provide reliable, high speed (100MHz+), large capture depth, open-source gateware that can be used on a FPGA development board you already own, or as replacement gateware for commercial logic analysers that do not work with open-source tools such as [sigrok](https://sigrok.org/).

This project aims to support FPGA boards with 10's MBs of capture memory (such as DDR3), which also have high-speed USB interfaces from which to download the captured data.

There are a number of other open-source logic analyzer projects, but these mostly focus on using limited internal FPGA memories (embedded block RAMs), and low-performance host interfaces (UART).

## Features
* 16, 24, 32 input channels supported.
* Run-length encoded (RLE) compression to extend the sample buffer depth.
* Support for boards with large memories (DDR, SDRAM).
* Up to 32 triggers supporting edge, level, value match modes.
* Support for boards with FTDI sync FIFO mode support (FT232H, FT2232H).
* Support for external clock sources.
* Continuous or one-shot capture modes.
* libsigrok support available (enabling support for Sigrok, Pulseview).

*A screenshot of Sigrok capturing a SPDIF signal at 100MHz with open-logic-bit running on a Digilent Digital Discovery;*
![Demo-spdif](docs/pulseview_spdif.png)

## Supported Boards
* [Digilent Digital Discovery](https://reference.digilentinc.com/test-and-measurement/digital-discovery/start)
* [Vicharak Vaaman](boards/vaaman_rah/README.md) through the RAH transport.
* More to come...

## Software
Compatible with Sigrok (via libsigrok), based on the following fork;
* [https://github.com/ultraembedded/libsigrok](https://github.com/ultraembedded/libsigrok)

*open-logic-bit also contains a built in test mode;*
![Demo-counter](docs/pulseview_counter.png)

## Vaaman RAH Logic Analyzer

The Vaaman target adds an 8-channel OpenLogicBit-style capture application to
the Vicharak RAH FPGA design. The FPGA captures `logic_i[7:0]` into block RAM,
then the CPU-side tool reads those samples through RAH and writes a VCD file
that PulseView can open directly.

Main files:

* `RAH-BIT/rtl/openlogicbit_rah_app.v` - FPGA capture application.
* `RAH-BIT/rtl/top.v` - RAH top level with the capture app wired in.
* `RAH-BIT/rtl/rah_var_defs.vh` - app id definitions.
* `tools/rah_olb_capture.py` - Vaaman CPU capture tool.
* `boards/vaaman_rah/README.md` - board-specific wiring notes.

### Vaaman Features

* Channels: 8 digital inputs.
* Default app id: `1`, defined as `OPENLOGICBIT` in `RAH-BIT/rtl/rah_var_defs.vh`.
* Default capture depth: `262144` samples.
* Default FPGA clock assumption: `100000000` Hz.
* Default sample rate requested by the tool: `10000000` samples/s.
* Output format: VCD.
* Viewer: PulseView, using `File -> Open`.

### Capture Depth

Capture depth is the number of samples stored per channel for one acquisition.
The current Vaaman RTL default is:

```verilog
parameter NUM_CHANNELS     = 8,
parameter SAMPLE_DEPTH     = 262144,
parameter SAMPLE_DEPTH_W   = 18
```

That means one capture stores up to `262144` sample instants. Each sample
contains all 8 input channels. At the default 10 MHz sample rate:

```text
capture_time = sample_count / sample_rate
capture_time = 262144 / 10000000 = 0.0262144 seconds
```

So the default full-depth capture covers about `26.2 ms`.

Examples:

| Sample rate | Samples | Capture time |
| --- | ---: | ---: |
| 1 MHz | 262144 | 262.144 ms |
| 10 MHz | 262144 | 26.214 ms |
| 25 MHz | 262144 | 10.486 ms |
| 50 MHz | 262144 | 5.243 ms |
| 100 MHz | 262144 | 2.621 ms |

Use `--samples 0` to request the maximum depth reported by the FPGA. Use
`--samples N` to request a shorter capture. If `N` is larger than the FPGA
depth, the tool clamps it to the maximum depth reported by the FPGA.

To increase the hardware depth, edit `SAMPLE_DEPTH` and `SAMPLE_DEPTH_W` in
`RAH-BIT/rtl/openlogicbit_rah_app.v`, rebuild the Efinity project, and confirm
that the design still fits the FPGA block RAM resources.

### Sample Rate

The capture app samples from the FPGA clock using a divider. The tool computes:

```text
divider = round(fpga_clock / sample_rate) - 1
actual_sample_rate = fpga_clock / (divider + 1)
```

With the default `--fpga-clock 100000000` and `--sample-rate 10000000`, the
divider is `9`, so the actual sample rate is exactly 10 MHz.

The requested sample rate must be positive. If the requested rate does not
divide evenly into the FPGA clock, the tool rounds to the nearest divider and
prints the actual rate after capture.

Common examples:

```sh
python3 tools/rah_olb_capture.py --sample-rate 1000000 --samples 0 -o capture_1mhz.vcd
python3 tools/rah_olb_capture.py --sample-rate 10000000 --samples 0 -o capture_10mhz.vcd
python3 tools/rah_olb_capture.py --sample-rate 50000000 --samples 65536 -o capture_50mhz.vcd
```

If your FPGA clock is not 100 MHz, pass it explicitly:

```sh
python3 tools/rah_olb_capture.py --fpga-clock 125000000 --sample-rate 10000000 --samples 0 -o capture.vcd
```

### Vaaman Input Pins

The Vaaman RAH top exposes:

```verilog
input [7:0] logic_i
```

Default pin mapping:

| Channel | RTL signal | FPGA pin | GPIO | Header pin |
| --- | --- | --- | --- | --- |
| 0 | `logic_i[0]` | M18 | GPIOL_18 | 35 |
| 1 | `logic_i[1]` | L18 | GPIOL_20 | 33 |
| 2 | `logic_i[2]` | L15 | GPIOL_17 | 31 |
| 3 | `logic_i[3]` | E09 | GPIOR_168 | 29 |
| 4 | `logic_i[4]` | K16 | GPIOL_62 | 36 |
| 5 | `logic_i[5]` | K17 | GPIOL_66 | 34 |
| 6 | `logic_i[6]` | L17 | GPIOL_24 | 32 |
| 7 | `logic_i[7]` | T08 | GPIOR_187 | 30 |

The included constraints configure weak pull-downs so disconnected channels
read low. If you change the constraints, do not leave FPGA inputs floating.

### Vaaman Setup

On Vaaman, enable FPGA communication from the Vicharak configuration utility,
load the RAH/OpenLogicBit bitstream, and install the RAH userspace service:

```sh
sudo apt update
sudo apt install rah-service
```

Check that the service is healthy before running captures:

```sh
sudo systemctl restart rah.service
sudo systemctl status rah.service --no-pager -l
```

The service must be `active (running)`. If it is core-dumping or restarting,
fix `rah.service` first. The capture tool cannot communicate with the FPGA
while the service is failing.

### Basic Capture Command

From the repository root on Vaaman:

```sh
sudo python3 tools/rah_olb_capture.py --sample-rate 10000000 --samples 0 -o capture.vcd
```

This command:

* talks to app id `1`;
* requests the FPGA maximum sample depth;
* samples at 10 MHz, assuming a 100 MHz FPGA clock;
* waits for capture completion;
* reads all samples through RAH;
* writes `capture.vcd`.

Open the result in PulseView with `File -> Open`.

### Recommended Bring-up Command

Use this command when checking a board or bitstream for the first time:

```sh
sudo python3 tools/rah_olb_capture.py --probe-rah --rah-timeout 10 --sample-rate 10000000 --samples 16 -o /tmp/capture.vcd --verbose
```

This first probes the built-in RAH version app at app id `0`, then captures
only 16 samples from the OpenLogicBit app. The short capture makes it easier to
separate service, bitstream, and readout problems.

### Capture Tool Options

Important options in `tools/rah_olb_capture.py`:

| Option | Default | Meaning |
| --- | ---: | --- |
| `--app-id` | `1` | RAH app id for the OpenLogicBit capture app. |
| `--output`, `-o` | `capture.vcd` | VCD output path. |
| `--samples`, `-n` | `0` | Number of samples to capture. `0` means FPGA maximum. |
| `--fpga-clock` | `100000000` | FPGA clock used to derive the sample divider. |
| `--sample-rate` | `10000000` | Requested capture sample rate in samples/s. |
| `--timeout` | `10.0` | Seconds to wait for capture completion. |
| `--rah-timeout` | `3.0` | Seconds allowed for individual RAH reads/writes. |
| `--max-read-bytes` | `100663278` | Maximum bytes requested in one `rah_read` call. |
| `--legacy-read` | off | Read one sample per command instead of using bulk readout. |
| `--probe-rah` | off | Probe RAH app id `0` before capture. |
| `--drain-timeout` | `0.05` | Time spent draining stale app responses at startup. |
| `--verbose`, `-v` | off | Print RAH command and response details. |

RAH can transfer at most `100663278` bytes in one userspace call. The capture
tool respects that limit for reads with `--max-read-bytes`, and its write path
splits larger writes into multiple packets if needed.

### RAH Packet Protocol

The Vaaman app uses 48-bit RAH packets. Command packets are:

```text
byte0       command
byte1       argument or zero
byte2..5    big-endian 32-bit value
```

Supported commands:

| Command | Name | Description |
| ---: | --- | --- |
| `0x01` | info | Return channel count and maximum capture depth. |
| `0x10` | set divider | Set sample period to `(divider + 1) / fpga_clock`. |
| `0x11` | set count | Set requested sample count. |
| `0x20` | arm | Start capture. |
| `0x21` | abort | Abort capture. |
| `0x30` | status | Return flags and captured sample count. |
| `0x40` | read | Read one captured sample packet. |
| `0x41` | bulk read start | ACK once, then stream all remaining sample packets. |

Responses:

| Response | Name | Description |
| ---: | --- | --- |
| `0x80` | ACK | Command accepted. |
| `0x81` | INFO | Byte 1 is channel count, bytes 2..5 are max depth. |
| `0x82` | STATUS | Byte 1 is flags, bytes 2..5 are captured samples. |
| `0x7f` | ERROR | Command rejected. |
| `0xa0` | SAMPLE | Low bits contain `logic_i[7:0]` sample value. |

### Troubleshooting

If the tool times out during the first write:

```text
RAH write timed out for app_id=1
```

check the RAH service first:

```sh
sudo systemctl status rah.service --no-pager -l
sudo journalctl -u rah.service -n 100 --no-pager
```

If the status shows `Result: core-dump` or `status=11/SEGV`, the service is
crashing. Reinstall or update it, then restart:

```sh
sudo systemctl stop rah.service
sudo systemctl reset-failed rah.service
sudo apt update
sudo apt install --reinstall rah-service
sudo systemctl daemon-reload
sudo systemctl restart rah.service
sudo systemctl status rah.service --no-pager -l
```

If the service is running but capture still fails, verify:

* FPGA communication overlay is enabled in the Vicharak configuration utility.
* The RAH/OpenLogicBit bitstream is loaded.
* The app id matches `RAH-BIT/rtl/rah_var_defs.vh`.
* `rah.service` is using the active DRM connector.
* The board has the expected `rah-service`, `librah`, and Python dependencies.

Useful diagnostic commands:

```sh
for x in /sys/class/drm/card*-*/status; do echo "$x: $(cat "$x")"; done
dpkg -l | grep -E 'rah|vicharak'
systemctl cat rah.service
```
