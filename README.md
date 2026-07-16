# Vaaman RAH Logic Analyzer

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
| 0 | `logic_i[0]` | M18 | GPIOL_18 | 35 |
| 1 | `logic_i[1]` | L18 | GPIOL_20 | 33 |
| 2 | `logic_i[2]` | L15 | GPIOL_17 | 31 |
| 3 | `logic_i[3]` | E09 | GPIOR_168 | 29 |
| 4 | `logic_i[4]` | K16 | GPIOL_62 | 36 |
| 5 | `logic_i[5]` | K17 | GPIOL_66 | 34 |
| 6 | `logic_i[6]` | L17 | GPIOL_24 | 32 |
| 7 | `logic_i[7]` | T08 | GPIOR_187 | 30 |

Use a common ground between the signal generator and Vaaman. The current
constraints use weak pull-downs so disconnected inputs read low.

## Current FPGA Limits

| Item | Value |
| --- | --- |
| RAH app id | `1` |
| Channels | `8` |
| Capture depth | `262144` samples |
| Capture clock | `25 MHz` from `rx_pixel_clk` |
| Timestamp-accurate command | `--clock-select 25 --sample-rate 25000000` |
| Safe bulk read settings | `--bulk-packets 256 --max-read-bytes 768` |

`--clock-select` is a host-side timing selection. It does not switch the FPGA
clock. With the current bitstream, selecting `100` makes timestamps 4x too fast
because the capture app is still clocked at 25 MHz.

## Build And Load

Open the Efinity project:

```text
effinity files/rah.xml
```

After generating a `.hex`, copy it to the Vaaman and program it:

```sh
sudo bitman -f ./tools/rah.hex
sudo systemctl restart rah.service
```

If `rah.service` was running during programming and RAH stops responding, stop
the service before programming, then start it after programming:

```sh
sudo systemctl stop rah.service
sudo bitman -f ./tools/rah.hex
sudo systemctl start rah.service
sleep 2
sudo systemctl status rah.service --no-pager -l
```

## Basic Capture

Minimal health check:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 1 \
  --read-mode legacy \
  -o /tmp/min_probe.vcd \
  --verbose
```

Normal one-shot bulk capture:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 4096 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/capture.vcd \
  --verbose
```

Open the resulting VCD in GTKWave or PulseView.

## Triggered Capture

Triggered one-shot capture stores pre-trigger history in a circular buffer,
waits for the trigger condition, then captures the requested post-trigger
samples. The FPGA does not accept a trigger until the requested pre-trigger
buffer is full.

Rising-edge trigger on channel 3:

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 4096 \
  --trigger-mode rising \
  --trigger-channel 3 \
  --pre-samples 512 \
  --post-samples 3583 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/trigger_rising_ch3.vcd \
  --verbose
```

Expected timing for this command:

| Item | Expected value |
| --- | ---: |
| Sample period | `40 ns` |
| Total samples | `4096` |
| Final VCD timestamp | `163800 ns` |
| Pre-trigger duration | `512 * 40 ns = 20480 ns` |
| Trigger edge position | `20480 ns` |

Validated test: a 100 kHz square wave on channel 3 has a `10000 ns` period. The
VCD can show rising edges at `480 ns` and `10480 ns` as pre-trigger history; the
trigger edge is the rising edge at `20480 ns`.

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
# Rising edge on channel 3:
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
  --samples 4096 \
  --trigger-mode rising \
  --trigger-channel 3 \
  --pre-samples 512 \
  --post-samples 3583 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/trigger_rising_ch3.vcd

# Falling edge on channel 0:
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 25 \
  --sample-rate 25000000 \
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
  --clock-select 25 \
  --sample-rate 25000000 \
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
  --clock-select 25 \
  --sample-rate 25000000 \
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

At 25 MHz, dropped pages are expected if host readout cannot keep up with the
FPGA page fill rate. The tool reports dropped pages as a warning and keeps
capturing by default; the VCD is still useful, but it contains a discontinuity
between pages. Use `--stop-on-drop` if you want the tool to stop at the first
reported drop.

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
--clock-select 25 --sample-rate 25000000
```

If the same captured samples are written with `--clock-select 100
--sample-rate 100000000`, the waveform appears as 400 kHz. That is a timestamp
mismatch, not a RAH upload-speed issue.

## Validated Results

| Mode | Command shape | Result |
| --- | --- | --- |
| Legacy | `--samples 1 --read-mode legacy` | Passed; reset/info/read path works. |
| Bulk | `--samples 4096 --bulk-read --max-read-bytes 768` | Passed. |
| Bulk | `--samples 0 --bulk-packets 256 --max-read-bytes 768` | Passed at full reported depth. |
| Triggered one-shot | `--trigger-mode rising --trigger-channel 3 --pre-samples 512 --post-samples 3583` | Passed with 100 kHz square wave. |
| Continuous | `--continuous --continuous-pages 4 --max-read-bytes 768` | Passed. |
| Continuous manual stop | `--continuous --continuous-pages 0 --max-read-bytes 768` | Passed; dropped-page warnings are reported, capture continues, and `Ctrl+C` saves the VCD. |

Known unsafe/limited settings:

| Setting | Result |
| --- | --- |
| `--bulk-packets 512 --max-read-bytes 768` | Stalled after partial readout. |
| `--clock-select 100 --sample-rate 100000000` | Transport can pass, but timestamps are wrong with the current 25 MHz FPGA clock. |

## Capture Tool Options

| Option | Meaning |
| --- | --- |
| `--app-id` | RAH app id. Default is `1`. |
| `--samples` | One-shot sample count. `0` requests FPGA maximum depth. |
| `--clock-select` | Host timing clock in MHz: `25`, `50`, or `100`. Use `25` for this bitstream. |
| `--sample-rate` | Requested VCD/sample rate. Use `25000000` for this bitstream. |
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

If all RAH reads time out after programming, restart `rah.service` after loading
the bitstream. If needed, stop it before programming and start it after.

If a rising-edge trigger times out, first run an immediate capture and confirm
the signal appears on the expected channel. A trigger will not complete if the
input is disconnected, on a different channel, or held steady.

If a 100 kHz signal appears as 400 kHz, use `--clock-select 25
--sample-rate 25000000`. The current FPGA capture clock is 25 MHz.

Keep `effinity files/ip/` in the repository. These are generated FIFO IP files
used by the Efinity project.

## Attribution

This repository started from the OpenLogicBit project and keeps the original
license. The active Vaaman design is a custom RAH-based implementation.
