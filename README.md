# Vaaman Logic Analyzer

8-channel FPGA logic analyzer for Vicharak Vaaman using the RAH transport.

This project is an OpenLogicBit-style capture app implemented as a custom RAH
FPGA application. It does not use the upstream OpenLogicBit AXI/DDR/FTDI capture
core in the active Vaaman build.

## Repository Layout

| Path | Purpose |
| --- | --- |
| `effinity files/` | Active Efinity project for the FPGA bitstream. Open `rah.xml` here. |
| `effinity files/rtl/openlogicbit_rah_app.v` | Logic analyzer RAH app: capture, trigger, pre/post buffer, readout. |
| `effinity files/rtl/top.v` | RAH top level with app id `1` wired to `logic_i[7:0]`. |
| `effinity files/ip/` | Efinity-generated FIFO IP. Keep these files in the repo. |
| `tools/rah_olb_capture.py` | Vaaman-side capture tool. Talks to RAH and writes VCD. |
| `bitstreams/openlogicbit_rah.hex` | Prebuilt bitstream image. |
| `boards/vaaman_rah/README.md` | Pinout and board notes. |

## Hardware

The analyzer captures `logic_i[7:0]`.

| Channel | RTL signal | FPGA pin | GPIO | Header pin |
| --- | --- | --- | --- | --- |
| 0 | `logic_i[0]` | T08 | GPIOR_187 | 30 |
| 1 | `logic_i[1]` | L17 | GPIOL_24 | 32 |
| 2 | `logic_i[2]` | K17 | GPIOL_66 | 34 |
| 3 | `logic_i[3]` | K16 | GPIOL_62 | 36 |
| 4 | `logic_i[4]` | E09 | GPIOR_168 | 29 |
| 5 | `logic_i[5]` | L15 | GPIOL_17 | 31 |
| 6 | `logic_i[6]` | L18 | GPIOL_20 | 33 |
| 7 | `logic_i[7]` | M18 | GPIOL_18 | 35 |

Implemented header channel layout:

```text
30  32  34  36
ch0 ch1 ch2 ch3

29  31  33  35
ch4 ch5 ch6 ch7
```

Use a common ground between the signal generator and Vaaman. The current
constraints use weak pull-downs so disconnected inputs read low.

## Current FPGA Limits

| Item | Value |
| --- | --- |
| RAH app id | `1` |
| Channels | `8` |
| Capture depth | `262144` samples |
| Capture clock in current source | `100 MHz` from `mipi_rx_cal_clk` |
| RAH transport/control clock | `25 MHz` from `rx_pixel_clk` |
| Timestamp-accurate command for rebuilt source | `--clock-select 100 --sample-rate 100000000` |
| Safe bulk read settings | `--bulk-packets 256 --max-read-bytes 768` |

`--clock-select` is a host-side timing selection. It does not switch the FPGA
clock by itself. The active source routes the analyzer app through async FIFOs
and clocks it from the 100 MHz MIPI RX calibration clock. If you are using an
older 25 MHz bitstream, keep using `--clock-select 25 --sample-rate 25000000`
until you rebuild and flash the 100 MHz source.

## Build And Load

Open the Efinity project:

```text
effinity files/rah.xml
```

After generating a `.hex`, copy it to the Vaaman and program it:

```sh
sudo bitman -f ./tools/rah.hex
sleep 60
sudo systemctl restart rah.service
```

If `rah.service` was running during programming and RAH stops responding, stop
the service before programming, then start it after programming:

```sh
sudo systemctl stop rah.service
sudo bitman -f ./tools/rah.hex
sleep 60
sudo systemctl start rah.service
sudo systemctl status rah.service --no-pager -l
```

## Basic Capture

Minimal health check:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 1 \
  --read-mode legacy \
  -o /tmp/min_probe.vcd \
  --verbose
```

Normal one-shot bulk capture:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 4096 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/capture.vcd \
  --verbose
```

Open the resulting VCD in GTKWave or PulseView.

## Sigrok / PulseView Output

The capture tool can also write a native sigrok session archive. Use a `.sr`
output path, or pass `--output-format sr` explicitly:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 65536 \
  --trigger-mode immediate \
  --read-mode bulk \
  --max-read-bytes 768 \
  -o /tmp/olb_immediate_100m.sr
```

Open `/tmp/olb_immediate_100m.sr` directly in PulseView or with sigrok tools.
The exported probes are named `ch0` through `ch7`.

Existing VCD captures can be converted without recapturing:

```sh
python3 tools/olb_vcd_to_sigrok.py \
  /tmp/olb_immediate_100m.vcd \
  --sample-rate 100000000 \
  -o /tmp/olb_immediate_100m.sr
```

For direct PulseView hardware-device integration, use the libsigrok driver
package in:

```text
tools/libsigrok-openlogicbit-rah/
```

That driver presents the RAH app as `OpenLogicBit RAH`, streams FPGA continuous
capture pages, and performs CPU-side pre/post trigger windowing for PulseView.

## Triggered Capture

Triggered one-shot capture stores pre-trigger history in a circular buffer,
waits for the trigger condition, then captures the requested post-trigger
samples. The FPGA does not accept a trigger until the requested pre-trigger
buffer is full.

Rising-edge trigger on header pin 29 / channel 4:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 4096 \
  --trigger-mode rising \
  --trigger-channel 4 \
  --pre-samples 512 \
  --post-samples 3583 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/trigger_rising_ch4.vcd \
  --verbose
```

Expected timing for this command:

| Item | Expected value |
| --- | ---: |
| Sample period | `10 ns` |
| Total samples | `4096` |
| Final VCD timestamp | `40950 ns` |
| Pre-trigger duration | `512 * 10 ns = 5120 ns` |
| Trigger edge position | `5120 ns` |

Previous 25 MHz validation: a 100 kHz square wave on channel 4 had a `10000 ns`
period, with the trigger edge at `20480 ns` for 512 pre-trigger samples. After
rebuilding the 100 MHz source, the same 512 pre-trigger samples should place
the trigger edge at `5120 ns`.

## Trigger Modes

Trigger modes are configured with `--trigger-mode`. Use `--trigger-channel N`
for a single input, or `--trigger-mask 0xNN` for a multi-channel condition.

| Mode | Condition |
| --- | --- |
| `immediate` | Start capturing as soon as `CMD_ARM` is accepted. This is the default and ignores trigger mask/value. |
| `rising` | Trigger when any selected channel changes from `0` to `1`. |
| `falling` | Trigger when any selected channel changes from `1` to `0`. |
| `high` | Trigger when all selected mask bits are `1`. |
| `low` | Trigger when all selected mask bits are `0`. |
| `value` | Trigger when `(sample & mask) == (value & mask)`. Use `--trigger-value`. |

Examples:

```sh
# Rising edge on header pin 29 / channel 4:
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 4096 \
  --trigger-mode rising \
  --trigger-channel 4 \
  --pre-samples 512 \
  --post-samples 3583 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/trigger_rising_ch4.vcd

# Falling edge on channel 0:
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 4096 \
  --trigger-mode falling \
  --trigger-channel 0 \
  --pre-samples 512 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/trigger_falling_ch0.vcd

# Wait until channels 0..3 equal 0b0101:
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 4096 \
  --trigger-mode value \
  --trigger-mask 0x0f \
  --trigger-value 0x05 \
  --pre-samples 1024 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/trigger_value_05.vcd
```

Edge triggers use the previous sampled value, so the signal must produce an
actual transition after the pre-trigger buffer has filled. Level and value
triggers can fire as soon as the pre-trigger buffer is full if the condition is
already true.

## Continuous Capture

Continuous mode uses ping-pong BRAM pages. The FPGA fills one page while the
host reads the other.

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --continuous \
  --continuous-pages 4 \
  --max-read-bytes 768 \
  -o /tmp/continuous.vcd \
  --verbose
```

Use `--continuous-pages 0` to run until interrupted. If host readout falls
behind, the FPGA sets overflow and increments the dropped-page counter.

Stop continuous capture in either of these ways:

```sh
# Stop automatically after four completed pages.
--continuous --continuous-pages 4

# Run until Ctrl+C.
--continuous --continuous-pages 0
```

When you press `Ctrl+C`, the tool sends `CMD_STOP`, flushes and closes the VCD,
and prints the output path. The VCD is also flushed after each completed page by
default, so long continuous captures keep the output file current as pages are
written. Flushes happen at page boundaries; if you interrupt during the first
page read, the file may contain only the VCD header because no complete page has
been decoded yet.

At 100 MHz, dropped pages are expected in continuous mode because host readout
cannot keep up with the FPGA page fill rate. The tool reports dropped pages as
a warning and keeps capturing by default; the VCD is still useful, but it
contains a discontinuity between pages. Use `--stop-on-drop` if you want the
tool to stop at the first reported drop.

Validated behavior: `--continuous-pages 0` keeps running after dropped-page
warnings, and `Ctrl+C` cleanly stops the FPGA app and saves the VCD after at
least one completed page has been written.

## Known-Frequency Check

A 100 kHz square wave generated from a 50 MHz source with:

```verilog
localparam integer HALF_PERIOD_CYCLES = 250;
```

has a 10 us period. With this bitstream it measures correctly only when the VCD
is written with:

```sh
--clock-select 100 --sample-rate 100000000
```

If an older 25 MHz bitstream is flashed but the samples are written with
`--clock-select 100 --sample-rate 100000000`, the waveform appears as 400 kHz.
That is a timestamp mismatch, not a RAH upload-speed issue.

For the 8-bit binary counter generator driven by a 50 MHz clock, use the same
100 MHz capture command. The VCD timestamps should advance in `10 ns` steps, not
`1 ns` steps. Expected per-channel frequencies:

| Input | Expected frequency | Expected period |
| --- | ---: | ---: |
| FPGAIO8 / channel 0 | `25 MHz` | `40 ns` |
| FPGAIO9 / channel 1 | `12.5 MHz` | `80 ns` |
| FPGAIO10 / channel 2 | `6.25 MHz` | `160 ns` |
| FPGAIO11 / channel 3 | `3.125 MHz` | `320 ns` |
| FPGAIO12 / channel 4 | `1.5625 MHz` | `640 ns` |
| FPGAIO13 / channel 5 | `781.25 kHz` | `1280 ns` |
| FPGAIO14 / channel 6 | `390.625 kHz` | `2560 ns` |
| FPGAIO15 / channel 7 | `195.3125 kHz` | `5120 ns` |

Because this is a multi-bit binary bus crossing into the analyzer sample clock
without a source-synchronous strobe, occasional invalid bus values can appear
when the sample lands during output skew. Check each channel's frequency
individually, or use a Gray-code counter if you need every captured bus value to
transition by only one bit.

Verify a captured counter VCD with:

```sh
python3 tools/verify_counter_vcd.py /tmp/olb_counter_100m_65536.vcd \
  --sample-rate 100000000
```

If only FPGAIO13, FPGAIO14, and FPGAIO15 are connected, generate a pasteable
debug report that still analyzes the disconnected/floating inputs:

```sh
python3 tools/verify_counter_vcd.py /tmp/olb_counter_100m_65536.vcd \
  --sample-rate 100000000 \
  --connected-fpgaio 13,14,15 \
  --paste-report \
  --max-anomalies 12 \
  --max-jumps 12 \
  --window 6
```

The verifier reports the VCD timestamp step, per-channel measured frequencies,
duty cycle, high/low pulse widths, short/long pulse anomalies, and counter
sequence jumps. Short pulses are glitches inside a cycle; long pulses are missed
or delayed edges. Use `--tolerance 0.25` to allow +/-25% pulse-width error, and
`--max-anomalies N` to control how many examples are printed per channel. Use
`--max-jumps N --window 6` to print the samples around each bad counter
transition.

Run the full hardware sampling-rate test with:

```sh
sudo python3 tools/test_sampling_rate.py \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 65536 \
  --connected-channels 0-7 \
  -o /tmp/olb_sampling_rate_100m.vcd
```

This performs a capture, runs the counter verifier, and fails if the VCD
timestamp step, measured counter frequencies, pulse anomalies, or sequence jumps
do not match the requested sample rate. To check an existing VCD without taking
a new capture, add `--skip-capture -o /tmp/olb_immediate_100m.vcd`.

Read the verifier output in this order:

| Field | Meaning |
| --- | --- |
| `timestamp_step_ns` | VCD time step. For 100 MS/s this must be `10 ns`; `1 ns` means the file was written with the wrong sample rate. |
| `short=` / `long=` | Per-channel pulse anomaly count. `short` usually means an input glitch; `long` usually means a missed or delayed edge. |
| `channel_pulse_anomalies` | Total pulse anomalies across all 8 channels. |
| `counter_glitches` / `sequence_jumps` | Number of times the decoded 8-bit value did not advance as the expected binary count. |
| `sequence_jump_bit_counts` | Which channels are most often involved in bad counter transitions. |
| `transition_groups` | For a subset capture, which connected channels changed together. |
| `transition_interval_med` | For a subset capture, the typical time between visible transitions. |
| `floating_transition_total` | Number of transitions seen on inputs that were marked disconnected. This should be near zero with stable pull-downs. |
| `changed_groups` | Which channels changed at the same sample, useful for spotting periodic cross-channel pickup or internal capture artifacts. |

If the channel frequencies and duty cycles match but `counter_glitches` is high,
the sample timing is correct and the issue is likely bus coherency: the analyzer
sampled while multiple binary-counter bits were changing. If only one or two
channels show bad frequency, duty, or many pulse anomalies, debug those physical
inputs first: check the header pin, constraint mapping, drive strength, ground,
and whether another device is still attached to the pin.

## Validated Results

The rows marked `25 MHz` were validated before the current 100 MHz clock-source
change. Rebuild and flash the current source before using the 100 MHz commands
above.

| Mode | Command shape | Result |
| --- | --- | --- |
| Legacy at 25 MHz | `--samples 1 --read-mode legacy` | Passed; reset/info/read path works. |
| Bulk at 25 MHz | `--samples 4096 --bulk-read --max-read-bytes 768` | Passed. |
| Bulk at 25 MHz | `--samples 0 --bulk-packets 256 --max-read-bytes 768` | Passed at full reported depth. |
| Triggered one-shot at 25 MHz | `--trigger-mode rising --trigger-channel 4 --pre-samples 512 --post-samples 3583` | Passed with 100 kHz square wave before the 100 MHz clock-source change. |
| Continuous at 25 MHz | `--continuous --continuous-pages 4 --max-read-bytes 768` | Passed before the 100 MHz clock-source change. |
| Continuous manual stop at 25 MHz | `--continuous --continuous-pages 0 --max-read-bytes 768` | Passed before the 100 MHz clock-source change; dropped-page warnings were reported, capture continued, and `Ctrl+C` saved the VCD. |
| 100 MHz source | `--clock-select 100 --sample-rate 100000000` | Implementation added; board validation pending after Efinity rebuild and flash. |

Known unsafe/limited settings:

| Setting | Result |
| --- | --- |
| `--bulk-packets 512 --max-read-bytes 768` | Stalled after partial readout. |
| `--clock-select 100 --sample-rate 100000000` with an older 25 MHz bitstream | Transport can pass, but timestamps are wrong. |

## Capture Tool Options

| Option | Meaning |
| --- | --- |
| `--app-id` | RAH app id. Default is `1`. |
| `--samples` | One-shot sample count. `0` requests FPGA maximum depth. |
| `--clock-select` | Host timing clock in MHz: `25`, `50`, or `100`. Use `100` after rebuilding this source. |
| `--sample-rate` | Requested VCD/sample rate. Use `100000000` after rebuilding this source. |
| `--read-mode legacy` | Read one sample per RAH command. Slow but useful for probing. |
| `--bulk-read` | Use bulk readout. This is the normal one-shot path. |
| `--max-read-bytes` | Max bytes per `rah_read`. `768` is validated. |
| `--bulk-packets` | Max sample packets per bulk burst. Keep at or below `256`. |
| `--continuous` | Run ping-pong continuous capture. |
| `--continuous-pages` | Number of completed pages to read. `0` means until Ctrl+C. |
| `--continuous-flush-pages` | Flush the VCD after this many continuous pages. Default is `1`; `0` flushes only on close. |
| `--stop-on-drop` | Stop continuous capture when the FPGA reports dropped pages. By default drops are warned and capture continues. |
| `--trigger-mode` | `immediate`, `rising`, `falling`, `high`, `low`, or `value`. |
| `--trigger-channel` | Single channel trigger shortcut. |
| `--trigger-mask` | Multi-channel trigger mask. |
| `--trigger-value` | Value used by `--trigger-mode value`. |
| `--pre-samples` | Samples retained before the trigger sample. |
| `--post-samples` | Samples captured after the trigger sample. |
| `--skip-reset` | Diagnostic only: do not send startup reset. |
| `--ignore-reset-timeout` | Diagnostic only: continue if startup reset times out. |
| `--dry-run` | Print derived timing and exit before opening RAH. |
| `--verbose` | Print RAH packet traffic. |

## RAH Command Protocol

RAH packets are 48 bits:

```text
byte0       command
byte1       argument
byte2..5    big-endian 32-bit value
```

| Code | Command | Purpose |
| ---: | --- | --- |
| `0x01` | `CMD_INFO` | Read channel count and maximum depth. |
| `0x10` | `CMD_SET_DIV` | Set sample divider. |
| `0x11` | `CMD_SET_COUNT` | Set one-shot sample count. |
| `0x12` | `CMD_SET_TRIGGER` | Configure trigger mode, mask, and value. |
| `0x13` | `CMD_SET_PRE` | Configure pre-trigger samples. |
| `0x14` | `CMD_SET_POST` | Configure post-trigger samples. |
| `0x20` | `CMD_ARM` | Start one-shot capture. |
| `0x21` | `CMD_ABORT` | Stop active capture/readout. |
| `0x22` | `CMD_RESET` | Reset app state. |
| `0x23` | `CMD_CONT_START` | Start continuous ping-pong capture. |
| `0x24` | `CMD_STOP` | Stop continuous capture. |
| `0x25` | `CMD_PAUSE` | Pause continuous sampling. |
| `0x26` | `CMD_RESUME` | Resume continuous sampling. |
| `0x30` | `CMD_STATUS` | Read capture status/counters. |
| `0x40` | `CMD_READ` | Legacy read of one sample. |
| `0x41` | `CMD_READ_START` | Start one-shot bulk readout. |
| `0x43` | `CMD_READ_PAGE` | Read next continuous page. |

Useful status flags from `CMD_STATUS arg=0`:

| Bit | Meaning |
| ---: | --- |
| 0 | Capture active. |
| 1 | Capture done. |
| 2 | Overflow/drop condition. |
| 3 | Readout active. |
| 4 | Control response pending. |
| 5 | Stream response pending. |
| 6 | Output FIFO full. |
| 7 | Input command queue empty. |

Example active trigger wait status:

```text
828100040000
```

This means `RESP_STATUS`, flags `0x81` (`active`, command queue empty), and
counter `0x00040000` (`262144`) while waiting for a trigger.

## Troubleshooting

If all RAH reads time out after programming, wait 60 seconds after `bitman`,
then restart `rah.service`. If needed, stop the service before programming and
start it after the 60 second wait. You can also add `--startup-delay 60` to the
first capture command after programming.

If RAH previously worked and then all app reads suddenly time out, remove
external equipment from the analyzer pins and retest the 1-sample probe with
only Vaaman connected. External adapters can disturb the board ground or leak
current through their ground path; for example, an FTDI adapter left connected or
another externally powered source with a shared/leaking ground can make RAH fail
even though the bitstream is correct.

If a rising-edge trigger times out, first run an immediate capture and confirm
the signal appears on the expected channel. A trigger will not complete if the
input is disconnected, on a different channel, or held steady.

If a 100 kHz signal appears as 400 kHz, the host timing and flashed bitstream do
not match. Use `--clock-select 100 --sample-rate 100000000` only after flashing
the 100 MHz build; use `--clock-select 25 --sample-rate 25000000` for older
25 MHz builds.

Keep `effinity files/ip/` in the repository. These are generated FIFO IP files
used by the Efinity project.

## Attribution

This repository started from the OpenLogicBit project and keeps the original
license. The active Vaaman design is a custom RAH-based implementation.
