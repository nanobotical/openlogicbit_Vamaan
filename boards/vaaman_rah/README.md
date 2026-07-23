# Vaaman RAH Board Notes

The active FPGA project is:

```text
effinity files/rah.xml
```

The logic analyzer app captures `logic_i[7:0]` and exposes it as RAH app id `1`.

## Pinout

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

Use a common ground between Vaaman and the active signal source. Disconnect
unused external adapters while testing RAH; an FTDI adapter left connected, or
another externally powered source with a shared/leaking ground path, can make
RAH app reads time out even when the bitstream is correct. The current
constraints configure weak pull-downs for the analyzer inputs.

## Known Good Test

Connect a 100 kHz square wave to header pin 29 / channel 4. After rebuilding
and flashing the current 100 MHz capture-clock source, wait 60 seconds, restart
`rah.service`, then run:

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

Expected VCD:

| Item | Value |
| --- | ---: |
| Final timestamp | `40950 ns` |
| Square-wave period | `10000 ns` |
| Trigger edge | `5120 ns` |

With the older 25 MHz bitstream, use `--clock-select 25 --sample-rate 25000000`
instead. That older build placed the trigger edge at `20480 ns` for 512
pre-trigger samples.
