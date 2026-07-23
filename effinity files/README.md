# Vaaman OpenLogicBit Efinity Project Files

Open `rah.xml` from this folder in Efinity.

This folder is self-contained for the Vaaman RAH logic analyzer project:

* `rah.xml` - Efinity project.
* `rah.peri.xml` - Peri Designer configuration, including the 8 capture pin mappings.
* `rtl/` - top-level RTL and the 8-channel OpenLogicBit RAH app.
* `ip/` - generated async/synchronous FIFO IP used by RAH.

Capture channels:

| Channel | Port | FPGA pin | GPIO | Header pin |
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
