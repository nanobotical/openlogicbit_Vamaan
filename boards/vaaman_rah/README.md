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
python3 tools/rah_olb_capture.py --clock-select 25 --sample-rate 25000000 --samples 0 -o capture.vcd
```

`--samples 0` means use the maximum depth reported by the FPGA. Open
`capture.vcd` in PulseView using `File -> Open`.

The tool assumes the RAH app id is 1. Override it with `--app-id` if you change
`RAH-BIT/rtl/rah_var_defs.vh`.

To check the host-side clock selector without opening RAH:

```sh
python3 tools/rah_olb_capture.py --clock-select 25 --sample-rate 25000000 --dry-run
python3 tools/rah_olb_capture.py --clock-select 50 --sample-rate 50000000 --dry-run
python3 tools/rah_olb_capture.py --clock-select 100 --sample-rate 100000000 --dry-run
```

The current Efinity constraints clock the capture app from `rx_pixel_clk`,
which is constrained at 25 MHz. Use 50 MHz or 100 MHz only with an FPGA build
that routes that clock to the capture app.

Load the FPGA bitstream with your normal Vaaman programming flow, restart
`rah.service`, then capture:

```sh
sudo vaaman-ctl -i /path/to/openlogicbit_rah.hex
sudo systemctl restart rah.service
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 100000 \
  -o /tmp/capture.vcd \
  --verbose
```

If `bitman` is not installed, use Vicharak's documented Linux loader:

```sh
sudo vaaman-ctl -h
sudo vaaman-ctl -i /path/to/openlogicbit_rah.hex
```

## Validated Transport Settings

The current Vaaman build has been verified at 25 MHz sample rate with these
readout modes:

| Mode | Command shape | Result |
| --- | --- | --- |
| Legacy | `--samples 120008 --read-mode legacy` | Passed. |
| Bulk | `--samples 65536 --bulk-packets 256 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 131072 --bulk-packets 256 --max-read-bytes 768` | Passed. |
| Bulk | `--samples 0 --bulk-packets 256 --max-read-bytes 768` | Passed at full reported depth. |
| Bulk | `--clock-select 100 --sample-rate 100000000 --samples 65536 --bulk-packets 256 --max-read-bytes 768` | Passed with 100 MHz host timing selected. |
| Bulk | `--clock-select 100 --sample-rate 100000000 --samples 0 --bulk-packets 256 --max-read-bytes 768` | Passed at full reported depth with 100 MHz host timing selected. |
| Bulk | `--samples 512 --bulk-packets 512 --max-read-bytes 768` | Stalled after 384 samples. |
| Bulk | `--samples 1024 --bulk-packets 1000 --max-read-bytes 6000` | Stalled after 1000 samples. |

Use the default bulk settings, or pass them explicitly:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 0 \
  --bulk-packets 256 \
  --max-read-bytes 768 \
  -o /tmp/capture.vcd
```

Large bulk bursts can stall in the RAH encoder/service framing path. The
capture engine and indexed sample validation work; the safe transport baseline
is `--bulk-packets 256 --max-read-bytes 768`.

Continuous ping-pong mode splits BRAM into two pages. The sampler fills one
page while the host reads the other as packed sample packets:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --continuous \
  --continuous-pages 8 \
  -o /tmp/capture_continuous.vcd
```

Use `--continuous-pages 0` to run until `Ctrl+C`. Continuous mode preserves the
selected sample resolution and can run indefinitely only when the average host
readout rate keeps up with the capture rate. If the host falls behind, the FPGA
sets overflow and increments the dropped-page status counter.

The 100 MHz rows validate the host timing selection and transport flow. They do
not by themselves prove that the FPGA capture app is physically clocked at
100 MHz. With the current constraints the app is clocked from `rx_pixel_clk`,
which is constrained at 25 MHz. Confirm true sample rate by feeding a known
frequency into a channel and measuring it in the VCD.

Do not leave a trailing `\` on the last line of a shell command. A final
backslash asks the shell for another continuation line. If `-o` is omitted, the
tool writes `capture.vcd` in the current directory.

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
* `0x22` - reset the logic analyzer app state.
* `0x23` - start continuous ping-pong page capture.
* `0x24` - stop continuous capture and publish the partial page, if any.
* `0x25` - pause continuous sampling.
* `0x26` - resume continuous sampling.
* `0x30` - status. Argument `0` returns captured sample count.
* `0x40` - read next captured sample.
* `0x41` - start bulk sample readout. The FPGA ACKs once, then streams
  captured samples as `0xa0` packets. Value `0` streams all remaining samples;
  a nonzero value limits the burst length.
* `0x43` - read the next completed ping-pong page as packed `0xa2` packets.

Sample responses are `0xa0` followed by a 32-bit sample index and an 8-bit
sample value:

```text
byte0       0xa0
byte1..4    sample index
byte5       logic_i[7:0]
```

Continuous page readout starts with a `0xa3` page header:

```text
byte0       0xa3
byte1       page flags, bit 0 is page id
byte2..5    page sample count
```

The page payload is streamed as packed `0xa2` packets:

```text
byte0       0xa2
byte1       valid sample count, 1 through 4
byte2..5    up to four logic_i[7:0] samples in order
```

Useful `0x30` status arguments for continuous mode are `7` for ready pages,
`8` for completed pages, `9` for streamed pages, `10` for dropped page events,
`11` for accepted continuous samples, and `13` for page-wait state.
