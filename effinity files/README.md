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
| 0 | `logic_i[0]` | M18 | GPIOL_18 | 35 |
| 1 | `logic_i[1]` | L18 | GPIOL_20 | 33 |
| 2 | `logic_i[2]` | L15 | GPIOL_17 | 31 |
| 3 | `logic_i[3]` | E09 | GPIOR_168 | 29 |
| 4 | `logic_i[4]` | K16 | GPIOL_62 | 36 |
| 5 | `logic_i[5]` | K17 | GPIOL_66 | 34 |
| 6 | `logic_i[6]` | L17 | GPIOL_24 | 32 |
| 7 | `logic_i[7]` | T08 | GPIOR_187 | 30 |
