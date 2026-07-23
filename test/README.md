# Internal Counter Efinity Test

This standalone Efinity project tests the RAH logic analyzer without external
analyzer input pins.

The OpenLogicBit analyzer app runs from a dedicated 100 MHz `system_clk` input.
`mipi_rx_cal_clk` is not used as the analyzer system clock in this test build.

The top-level design feeds an internal 8-bit counter directly into
`openlogicbit_rah_app`:

```verilog
.sample_i(internal_counter_q)
```

The counter increments every other `system_clk` cycle. With `system_clk` at
100 MHz and the analyzer sampling at 100 MS/s, the expected per-channel
frequencies are:

| Analyzer channel | Counter bit | Expected frequency |
| --- | --- | --- |
| ch0 | bit 0 | 25 MHz |
| ch1 | bit 1 | 12.5 MHz |
| ch2 | bit 2 | 6.25 MHz |
| ch3 | bit 3 | 3.125 MHz |
| ch4 | bit 4 | 1.5625 MHz |
| ch5 | bit 5 | 781.25 kHz |
| ch6 | bit 6 | 390.625 kHz |
| ch7 | bit 7 | 195.3125 kHz |

Build `rah_internal_counter.xml` in Efinity, program the generated `.hex`, wait
about 60 seconds, then restart `rah.service`.

## Capture Test

```sh
sudo python3 tools/rah_olb_capture.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --samples 65536 \
  --trigger-mode value \
  --trigger-mask 0xff \
  --trigger-value 0x00 \
  --pre-samples 0 \
  --post-samples 65535 \
  --bulk-read \
  --max-read-bytes 768 \
  -o /tmp/olb_internal_counter_100m.vcd \
  --verbose
```

## Verify Test

```sh
python3 tools/verify_counter_vcd.py /tmp/olb_internal_counter_100m.vcd \
  --sample-rate 100000000 \
  --connected-channels 0-7 \
  --paste-report \
  --max-anomalies 12 \
  --max-jumps 12 \
  --window 6
```

Expected result: timestamp step is 10 ns, all channel frequencies match, and
`counter_glitches=0`.

## Continuous Stall Test

Use continuous mode to measure whether ping-pong readout falls behind the
sampler:

```sh
sudo python3 tools/rah_olb_capturedrop.py \
  --rah-timeout 10 \
  --clock-select 100 \
  --sample-rate 100000000 \
  --continuous \
  --continuous-pages 16 \
  --continuous-poll-interval 0 \
  --continuous-flush-pages 1 \
  --stop-on-drop \
  --max-read-bytes 768 \
  -o /tmp/olb_internal_counter_continuous_100m.vcd
```

The host prints `dropped_sample_slots` and `max_stall`. At 100 MS/s, one sample
slot is 10 ns, so `max_stall=5000` means a 50 us stall.
