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
* Current bitstream capture clock: `25 MHz` from `rx_pixel_clk`.
* Default sample rate requested by the tool: `10000000` samples/s.
* Hardware-tested timestamp-accurate sample rate: `25000000` samples/s.
* Continuous mode: ping-pong page capture with packed page readout.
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

With the current Vaaman bitstream, the analyzer app is clocked from 25 MHz
`rx_pixel_clk`. Use `--clock-select 25` for timestamp-accurate VCD output. For
example, `--clock-select 25 --sample-rate 25000000` gives divider `0`, so the
actual sample rate is exactly 25 MHz.

The requested sample rate must be positive. If the requested rate does not
divide evenly into the FPGA clock, the tool rounds to the nearest divider and
prints the actual rate after capture.

For host-side timing calculations, `--clock-select` chooses the FPGA clock value
used by the Python tool:

```sh
python3 tools/rah_olb_capture.py --clock-select 25 --sample-rate 25000000 --dry-run
python3 tools/rah_olb_capture.py --clock-select 50 --sample-rate 50000000 --dry-run
python3 tools/rah_olb_capture.py --clock-select 100 --sample-rate 100000000 --dry-run
```

`--clock-select` does not switch FPGA clocks by itself. The current Vaaman
Efinity design routes `rx_pixel_clk` to the RAH capture app, and that clock is
25 MHz. Selecting 50 MHz or 100 MHz in the host tool without changing the FPGA
clock only changes the VCD timestamps.

Known-frequency check: a 100 kHz square wave generated from a 50 MHz source with
`HALF_PERIOD_CYCLES = 250` has a 10 us period. With the current bitstream it
measures correctly when captured with `--clock-select 25 --sample-rate
25000000`. If the same samples are written with `--clock-select 100
--sample-rate 100000000`, the VCD appears 4x too fast and the 100 kHz signal
appears as 400 kHz. That is a timestamp mismatch, not a RAH upload-speed effect.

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

### Load The Bitstream

Load the RAH/OpenLogicBit bitstream with your normal Vaaman FPGA programming
flow, then restart `rah.service` before capturing:

```sh
sudo vaaman-ctl -i /path/to/openlogicbit_rah.hex
sudo systemctl restart rah.service
```

If `bitman` is not installed on your Vaaman image, use Vicharak's documented
Linux loader instead:

```sh
sudo vaaman-ctl -h
sudo vaaman-ctl -i /path/to/openlogicbit_rah.hex
```

For persistent SPI flash programming, Vicharak documents `flashcp` followed by
`read_from_flash`.

Then run capture:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 100000 \
  -o /tmp/capture.vcd \
  --verbose
```

### Basic Capture Command

From the repository root on Vaaman:

```sh
sudo python3 tools/rah_olb_capture.py --clock-select 25 --sample-rate 25000000 --samples 0 -o capture.vcd
```

This command:

* talks to app id `1`;
* requests the FPGA maximum sample depth;
* samples at 25 MHz, assuming the current 25 MHz `rx_pixel_clk` capture clock;
* waits for capture completion;
* reads all samples through RAH;
* writes `capture.vcd`.

Open the result in PulseView with `File -> Open`.

### Recommended Bring-up Command

Use this command when checking a board or bitstream for the first time:

```sh
sudo python3 tools/rah_olb_capture.py --rah-timeout 10 --clock-select 25 --sample-rate 25000000 --samples 16 -o /tmp/capture.vcd --verbose
```

This captures only 16 samples from the OpenLogicBit app. The short capture
makes it easier to separate service, bitstream, and readout problems. The
optional `--probe-rah` check talks to app id `0`; some working images do not
answer that probe, so do not use it as the first pass for app id `1` bring-up.

### Validated Vaaman Results

The following combinations were verified on Vaaman with the current RAH
OpenLogicBit app loaded and `rah.service` active:

| Mode | Command shape | Result |
| --- | --- | --- |
| Legacy | `--samples 1 --read-mode legacy` | Passed; reset/read path works. |
| Legacy | `--samples 120008 --read-mode legacy` | Passed. |
| Bulk | `--samples 128 --bulk-packets 128 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 256 --bulk-packets 256 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 1024 --bulk-packets 256 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 4096 --bulk-packets 256 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 65536 --bulk-packets 256 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 131072 --bulk-packets 256 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 0 --bulk-packets 256 --max-read-bytes 768` | Passed at full reported depth. |
| Bulk | `--clock-select 100 --sample-rate 100000000 --samples 1024 --bulk-packets 256 --max-read-bytes 768` | Transport passed, but VCD timing is 4x too fast with the current 25 MHz capture clock. |
| Bulk | `--clock-select 100 --sample-rate 100000000 --samples 65536 --bulk-packets 256 --max-read-bytes 768` | Transport passed, but timestamps do not match the current bitstream clock. |
| Bulk | `--clock-select 100 --sample-rate 100000000 --samples 0 --bulk-packets 256 --max-read-bytes 768` | Transport passed at full reported depth, but timestamps do not match the current bitstream clock. |
| Continuous | `--clock-select 25 --sample-rate 25000000 --continuous --continuous-pages 4 --max-read-bytes 768` | Passed. |
| Continuous | `--clock-select 100 --sample-rate 100000000 --continuous --continuous-pages 4 --max-read-bytes 768` | Transport passed, but VCD timing is 4x too fast with the current 25 MHz capture clock. |
| Triggered one-shot | `--clock-select 25 --sample-rate 25000000 --samples 4096 --trigger-mode rising --trigger-channel 3 --pre-samples 512 --post-samples 3583 --bulk-read --max-read-bytes 768` | Passed with a 100 kHz square wave on channel 3. VCD spans 0 ns to 163800 ns; rising edges repeat every 10000 ns. |
| Bulk | `--samples 512 --bulk-packets 512 --max-read-bytes 768` | Stalled after 384 samples. |
| Bulk | `--samples 1024 --bulk-packets 1000 --max-read-bytes 6000` | Stalled after 1000 samples. |

Treat `--bulk-packets 256 --max-read-bytes 768` as the validated one-shot
transport baseline. Large bulk bursts can stall in the RAH encoder/service
framing path even though the capture engine itself is healthy. Continuous mode
does not use `--bulk-packets`; it reads packed page packets and has been tested
with 768-byte host reads. Use `--clock-select 25 --sample-rate 25000000` for
timestamp-accurate VCD files on the current bitstream.

Confirm board-level sample timing by feeding a known frequency into a channel
and measuring it in the VCD. The current known-good timing check is a 100 kHz
square wave that measures correctly with the 25 MHz command.

When writing multi-line shell commands, do not leave a trailing `\` on the last
line. A final backslash asks the shell for another continuation line. If `-o`
is omitted, the tool writes to `capture.vcd` in the current directory.

### Capture Tool Options

Important options in `tools/rah_olb_capture.py`:

| Option | Default | Meaning |
| --- | ---: | --- |
| `--app-id` | `1` | RAH app id for the OpenLogicBit capture app. |
| `--output`, `-o` | `capture.vcd` | VCD output path. |
| `--samples`, `-n` | `0` | Number of samples to capture. `0` means FPGA maximum. |
| `--fpga-clock` | `100000000` | FPGA clock used to derive the sample divider. |
| `--clock-select` | off | Preset FPGA clock selector in MHz: `25`, `50`, or `100`. Overrides `--fpga-clock`. |
| `--sample-rate` | `10000000` | Requested capture sample rate in samples/s. |
| `--timeout` | `10.0` | Seconds to wait for capture completion. |
| `--rah-timeout` | `3.0` | Seconds allowed for individual RAH reads/writes. |
| `--read-mode` | `bulk` | One-shot readout mode. `bulk` streams raw samples fastest; `legacy` reads one sample per command. |
| `--max-read-bytes` | `768` | Maximum bytes requested in one `rah_read` call. |
| `--bulk-packets` | `256` | Maximum sample packets requested from the FPGA in one bulk burst. Keep this at or below `256` with the current RAH encoder. |
| `--continuous` | off | Run ping-pong continuous capture and stream completed pages to the VCD. |
| `--continuous-pages` | `0` | Number of completed ping-pong pages to read. `0` means run until `Ctrl+C`. |
| `--continuous-poll-interval` | `0.001` | Seconds to wait before polling again when no page is ready. |
| `--trigger-mode` | `immediate` | One-shot trigger mode: `immediate`, `rising`, `falling`, `high`, `low`, or `value`. |
| `--trigger-channel` | off | Single channel index to trigger on. This is shorthand for a one-bit trigger mask. |
| `--trigger-mask` | off | Bit mask of channels used by the trigger, such as `0x01` for channel 0. |
| `--trigger-value` | off | Value used by `--trigger-mode value`, masked by `--trigger-mask`. |
| `--pre-samples` | `0` | Number of samples to keep before the trigger sample. |
| `--post-samples` | fills request | Number of samples to capture after the trigger sample. |
| `--legacy-read` | off | Compatibility alias for `--read-mode legacy`. |
| `--bulk-read` | off | Compatibility alias for `--read-mode bulk`. |
| `--probe-rah` | off | Probe RAH app id `0` before capture. |
| `--startup-delay` | `0.0` | Wait this many seconds after draining stale responses before the first app command. Useful after reprogramming. |
| `--skip-reset` | off | Do not send startup `CMD_RESET`. Use only for diagnosing reset-response timeouts. |
| `--ignore-reset-timeout` | off | Continue to `CMD_INFO` if startup `CMD_RESET` times out. Use only for diagnostics. |
| `--drain-timeout` | `0.05` | Time spent draining stale app responses at startup. |
| `--dry-run` | off | Print derived divider/timing and exit before opening RAH. |
| `--verbose`, `-v` | off | Print RAH command and response details. |

RAH can transfer at most `100663278` bytes in one userspace call. The capture
tool defaults to bulk readout with 768-byte host reads, while the updated RAH
encoder splits long FPGA-to-CPU streams across video frames. Use
`--read-mode legacy` only as a fallback when debugging a board or service
problem. The write path splits larger writes into multiple packets if needed.
The current RAH encoder can stall on a final partial frame if a bulk burst is
too large, so the capture tool defaults to 256 sample packets per burst and
rejects larger `--bulk-packets` values.

Triggered one-shot capture keeps a circular pre-trigger buffer until the trigger
condition matches, then captures the requested post-trigger samples. The output
VCD starts at the oldest retained pre-trigger sample and includes the trigger
sample. The FPGA only accepts a trigger after the requested pre-trigger buffer
has filled, so early input edges remain visible as history instead of ending
the pre-capture window too soon.

Example: trigger on a rising edge on channel 0, keep 512 samples before the
trigger, and capture 3583 samples after it (`512 + 1 + 3583 = 4096` total):

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 4096 \
  --trigger-mode rising \
  --trigger-channel 0 \
  --pre-samples 512 \
  --post-samples 3583 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/capture_trigger_rising.vcd
```

Validated channel 3 timing example: with `--sample-rate 25000000`,
`--samples 4096`, `--pre-samples 512`, and `--post-samples 3583`, each sample is
40 ns. A 100 kHz square wave has a 10000 ns period, so a capture can show rising
edges at 480 ns and 10480 ns as pre-trigger history. The trigger edge is the
rising edge at 20480 ns because `512 * 40 ns = 20480 ns`. The final VCD timestamp
is 163800 ns because sample indexes run from 0 to 4095.

Example: trigger when channels selected by `0x0f` equal `0x05`:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 4096 \
  --trigger-mode value \
  --trigger-mask 0x0f \
  --trigger-value 0x05 \
  --pre-samples 1024 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/capture_trigger_value.vcd
```

Continuous ping-pong mode splits BRAM into two pages. The sampler fills one
page while the host reads the other as packed sample packets:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --continuous \
  --continuous-pages 8 \
  --max-read-bytes 768 \
  -o /tmp/capture_continuous.vcd
```

The following command tests the transport path with 100 MHz host timing selected,
but it is not timestamp-accurate unless the FPGA capture clock is also changed
to 100 MHz:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --continuous \
  --continuous-pages 4 \
  --max-read-bytes 768 \
  -o /tmp/olb_pingpong_100m.vcd
```

Use `--continuous-pages 0` to run until interrupted. This mode preserves the
selected sample resolution and can run indefinitely only when the average host
readout rate keeps up with the capture rate. If the host falls behind, the FPGA
sets overflow and increments the dropped-page status counter.

### RAH Packet Protocol

The Vaaman app uses 48-bit RAH packets. Command packets are:

```text
byte0       command
byte1       argument or zero
byte2..5    big-endian 32-bit value
```

Supported commands:

| Code | Name | Arg byte | Value bytes | Success response | Failure response | Host use |
| ---: | --- | --- | --- | --- | --- | --- |
| `0x01` | `CMD_INFO` | Ignored. | Ignored. | `RESP_INFO`: byte 1 is channel count; bytes 2..5 are max depth. | None expected. | First capability check after reset. |
| `0x10` | `CMD_SET_DIV` | Ignored. | Divider. Sample period is `(divider + 1) / fpga_clock`. | `RESP_ACK`: byte 1 echoes `0x10`; bytes 2..5 echo divider. | None expected. | Set sample rate before one-shot or continuous capture. |
| `0x11` | `CMD_SET_COUNT` | Ignored. | Requested one-shot sample count. `0` means max depth. | `RESP_ACK`: byte 1 echoes `0x11`; bytes 2..5 echo requested count. | None expected. | One-shot setup only. Continuous mode ignores this count. |
| `0x12` | `CMD_SET_TRIGGER` | Trigger mode. | `{16'b0, mask[7:0], value[7:0]}`. | `RESP_ACK`: byte 1 echoes `0x12`; bytes 2..5 echo mask/value. | `ERR_BAD_CMD` if mode is invalid. | Configure one-shot trigger matching. |
| `0x13` | `CMD_SET_PRE` | Ignored. | Pre-trigger sample count. | `RESP_ACK`: byte 1 echoes `0x13`; bytes 2..5 echo count. | None expected. | Configure retained pre-trigger samples. |
| `0x14` | `CMD_SET_POST` | Ignored. | Post-trigger sample count. | `RESP_ACK`: byte 1 echoes `0x14`; bytes 2..5 echo count. | None expected. | Configure post-trigger samples after the trigger sample. |
| `0x20` | `CMD_ARM` | Ignored. | Ignored. | `RESP_ACK`: byte 1 echoes `0x20`; bytes 2..5 are the clamped target count. | `ERR_BUSY` if capture is already active. | Start one-shot capture. |
| `0x21` | `CMD_ABORT` | Ignored. | Ignored. | `RESP_ACK`: byte 1 echoes `0x21`; value `0`. | None expected. | Stop active capture/readout without clearing the loaded bitstream. |
| `0x22` | `CMD_RESET` | Ignored. | Ignored. | `RESP_ACK`: byte 1 echoes `0x22`; value `0`. | None expected. | Clear app state at startup. This is the first command sent by the host tool. |
| `0x23` | `CMD_CONT_START` | Ignored. | Ignored. | `RESP_ACK`: byte 1 echoes `0x23`; bytes 2..5 are ping-pong page depth. | `ERR_BUSY` if one-shot or page readout is active; `ERR_BAD_CMD` means the bitstream is older than the host script. | Start continuous ping-pong capture. |
| `0x24` | `CMD_STOP` | Ignored. | Ignored. | `RESP_ACK`: byte 1 echoes `0x24`; low bits contain completed page count visible at stop time. | None expected. | Stop continuous capture and publish a partial current page if present. |
| `0x25` | `CMD_PAUSE` | Ignored. | Ignored. | `RESP_ACK`: byte 1 echoes `0x25`; bytes 2..5 are continuous sample index. | `ERR_NO_DATA` if not in continuous mode. | Pause continuous sampling while keeping completed pages. |
| `0x26` | `CMD_RESUME` | Ignored. | Ignored. | `RESP_ACK`: byte 1 echoes `0x26`; bytes 2..5 are continuous sample index. | `ERR_NO_DATA` if not in continuous mode. | Resume continuous sampling after pause. |
| `0x30` | `CMD_STATUS` | Status selector. | Ignored. | `RESP_STATUS`: byte 1 is flags; bytes 2..5 are selected counter. | None expected. | Poll one-shot completion and continuous page/drop counters. |
| `0x40` | `CMD_READ` | Ignored. | Ignored. | `RESP_SAMPLE`: bytes 1..4 are sample index; byte 5 is sample bits. | `ERR_NO_DATA` if no captured samples remain. | Legacy one-sample-at-a-time readout. |
| `0x41` | `CMD_READ_START` | Ignored. | Burst length in sample packets. `0` means all remaining. | `RESP_ACK`: byte 1 echoes `0x41`; bytes 2..5 are accepted burst length. Followed by `RESP_SAMPLE` stream packets. | `ERR_NO_DATA` if no captured samples remain. | Bulk one-shot readout. Keep bursts at `256` packets with the current encoder. |
| `0x43` | `CMD_READ_PAGE` | Ignored. | Ignored. | `RESP_PAGE`: byte 1 bit 0 is page id; bytes 2..5 are page sample count. Followed by `RESP_PACKED` stream packets. | `ERR_NO_DATA` if no completed page is ready; `ERR_BUSY` if another readout is active. | Continuous ping-pong page readout. |

Typical one-shot command sequence:

| Step | Command | Purpose |
| ---: | --- | --- |
| 1 | `CMD_RESET` | Clear stale state from a previous run. |
| 2 | `CMD_INFO` | Read channel count and max depth. |
| 3 | `CMD_SET_DIV` | Program the sample divider. |
| 4 | `CMD_SET_COUNT` | Program requested capture length. |
| 5 | `CMD_SET_TRIGGER`, `CMD_SET_PRE`, `CMD_SET_POST` | Optional: configure trigger/pre/post capture. |
| 6 | `CMD_ARM` | Start one-shot capture. |
| 7 | `CMD_STATUS arg=0` | Poll until the active flag clears and done flag sets. |
| 8 | `CMD_READ_START value=N` | Stream up to `N` `RESP_SAMPLE` packets per burst. |

`CMD_SET_TRIGGER` mode values:

| Arg | Mode | Match condition |
| ---: | --- | --- |
| `0` | immediate | Start capturing immediately; trigger mask/value are ignored. |
| `1` | rising | Any masked channel transitions from `0` to `1`. |
| `2` | falling | Any masked channel transitions from `1` to `0`. |
| `3` | high | All masked channels are high. |
| `4` | low | All masked channels are low. |
| `5` | value | `(sample & mask) == (value & mask)`. |

Typical continuous command sequence:

| Step | Command | Purpose |
| ---: | --- | --- |
| 1 | `CMD_RESET` | Clear stale state from a previous run. |
| 2 | `CMD_INFO` | Read channel count and max one-shot depth. |
| 3 | `CMD_SET_DIV` | Program the sample divider. |
| 4 | `CMD_CONT_START` | Start ping-pong sampling. |
| 5 | `CMD_READ_PAGE` | Read one completed page when available. |
| 6 | `CMD_STATUS arg=10` | Optional: check dropped-page counter. |
| 7 | `CMD_STOP` | Stop continuous capture and publish any partial page. |

Responses:

| Response | Name | Description |
| ---: | --- | --- |
| `0x80` | ACK | Command accepted. |
| `0x81` | INFO | Byte 1 is channel count, bytes 2..5 are max depth. |
| `0x82` | STATUS | Byte 1 is flags, bytes 2..5 are the selected status counter. |
| `0x7f` | ERROR | Command rejected. |
| `0xa0` | SAMPLE | Bytes 1..4 contain the sample index; byte 5 contains `logic_i[7:0]`. |
| `0xa2` | PACKED | Byte 1 is sample count `1..4`; bytes 2..5 are sample values. |
| `0xa3` | PAGE | Byte 1 contains page flags; bytes 2..5 contain page sample count. |

Error codes:

| Code | Name | Meaning |
| ---: | --- | --- |
| `0x01` | `ERR_BAD_CMD` | Unsupported command. If this appears for `0x23`, the flashed bitstream is older than the host script. |
| `0x02` | `ERR_BUSY` | Command cannot run because capture or readout is active. |
| `0x03` | `ERR_NO_DATA` | Requested data is not available. |

`RESP_STATUS` flag byte:

| Bit | Name | Meaning when set |
| ---: | --- | --- |
| 7 | `data_queue_empty` | No host command is waiting in the app receive FIFO. |
| 6 | `wr_fifo_full` | App transmit FIFO is full. |
| 5 | `stream_valid` | A stream packet is queued for transmit. |
| 4 | `ctrl_valid` | A control response is queued for transmit. |
| 3 | `readout_active` | One-shot bulk or continuous page readout is active. |
| 2 | `overflow` | Continuous mode dropped or stalled because the host fell behind. |
| 1 | `capture_done` | One-shot capture has completed. |
| 0 | `capture_active` | Capture is currently running. |

Raw sample packets use the full 40-bit response payload:

```text
byte0       0xa0
byte1..4    sample_index, big-endian 32-bit
byte5       sample bits, logic_i[7:0]
```

The host validates every sample index during legacy and bulk readout. A skipped,
repeated, or out-of-order packet fails the capture instead of writing a corrupt
VCD.

Continuous page readout starts with a page header:

```text
byte0       0xa3
byte1       page flags, bit 0 is page id
byte2..5    page sample count, big-endian 32-bit
```

The FPGA then streams packed sample packets:

```text
byte0       0xa2
byte1       valid sample count, 1 through 4
byte2..5    up to four logic_i[7:0] samples in order
```

The host writes continuous pages directly to the VCD as they arrive instead of
holding the whole capture in Python memory.

Useful `CMD_STATUS` selectors for continuous mode:

| Argument | Value |
| ---: | --- |
| `7` | Completed pages waiting for host readout. |
| `8` | Total pages completed by the sampler. |
| `9` | Total pages streamed to the host. |
| `10` | Dropped page events because the host fell behind. |
| `11` | Continuous samples accepted into page RAM. |
| `13` | Page-wait state; `1` means sampling is waiting for a page to become free. |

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

If the first app command is accepted but no reset response arrives:

```text
resetting logic analyzer app
ERROR: RAH read timed out for app_id=1 ... Command was 0x22.
```

the host has not reached trigger setup yet. First reprogram with the service
stopped, then start the service and give it time to bind:

```sh
sudo systemctl stop rah.service
sudo bitman -f ./tools/new.hex
sleep 1
sudo systemctl start rah.service
sleep 2
sudo systemctl status rah.service --no-pager -l
```

Then run a verbose one-sample probe:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --startup-delay 2 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 1 \
  --read-mode legacy \
  -o /tmp/olb_startup_probe.vcd \
  --verbose
```

If that still times out on `CMD_RESET`, check whether app id `1` answers
`CMD_INFO` at all:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --skip-reset \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 1 \
  --read-mode legacy \
  -o /tmp/olb_skip_reset_probe.vcd \
  --verbose
```

If `--skip-reset` also times out at `CMD_INFO`, the flashed bitstream is not
responding as the OpenLogicBit app at app id `1`. Recheck that `new.hex` was
built from the current Efinity RTL copy and that the app id has not changed.

If reset, info, and divider commands respond but continuous start fails with:

```text
RAH response app=1 data=7f2300000001
RuntimeError: FPGA rejected command 0x23 with error 0x01
```

the host script is newer than the flashed bitstream. Error `0x01` is
`ERR_BAD_CMD`, and command `0x23` is `CMD_CONT_START`. Rebuild and flash from
RTL that contains `CMD_CONT_START` and `CMD_READ_PAGE`:

```sh
grep -n "CMD_CONT_START\|CMD_READ_PAGE" "/path/to/efinity/project/rtl/openlogicbit_rah_app.v"
```

Useful diagnostic commands:

```sh
for x in /sys/class/drm/card*-*/status; do echo "$x: $(cat "$x")"; done
dpkg -l | grep -E 'rah|vicharak'
systemctl cat rah.service
```

In the updated RTL, `CMD_READ_START` uses the command value as a burst length:
`0` streams all remaining samples for compatibility, and a nonzero value
streams at most that many sample packets before returning to command mode.

If a bulk read is interrupted, the FPGA app may still be in bulk readout
mode and may not answer the next `CMD_INFO` request. In that case the next run
can fail at:

```text
requesting FPGA capture info
RAH write app=1 cmd=0x01 value=0
RAH read app=1 len=6
ERROR: RAH read timed out for app_id=1
```

Recover by pressing `Ctrl+C`, then running a one-sample legacy capture to reset
the app state:

```sh
sudo python3 tools/rah_olb_capture.py --rah-timeout 10 --timeout 2 --clock-select 25 --sample-rate 25000000 --samples 1 --read-mode legacy -o /tmp/reset_test.vcd
```

After recovery, retry the validated default bulk readout:

```sh
sudo python3 tools/rah_olb_capture.py --rah-timeout 10 --clock-select 25 --sample-rate 25000000 --samples 65536 -o capture.vcd
```
