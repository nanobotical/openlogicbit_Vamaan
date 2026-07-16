# Vaaman RAH Board Notes

The active FPGA project is:

```text
effinity files/rah.xml
```

The logic analyzer app captures `logic_i[7:0]` and exposes it as RAH app id `1`.

## Pinout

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

Use a common ground between Vaaman and the signal source. The current
constraints configure weak pull-downs for the analyzer inputs.

## Known Good Test

Connect a 100 kHz square wave to header pin 29 / channel 3 and run:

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

Expected VCD:

| Item | Value |
| --- | ---: |
| Final timestamp | `163800 ns` |
| Square-wave period | `10000 ns` |
| Trigger edge | `20480 ns` |

Earlier edges at `480 ns` and `10480 ns` are expected pre-trigger history.
