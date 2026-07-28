# RAH App Reference Guide

This folder is a practical reference for building a new RAH-integrated FPGA app from scratch.

It is written for this repository's current structure, where the active Efinity design lives under:

```text
effinity files/
```

Use these notes when creating a new app, such as a different logic analyzer core with a new capture architecture, trigger engine, compression path, or storage backend.

## Reading Order

1. [01_system_map.md](01_system_map.md)
2. [02_rah_packet_protocol.md](02_rah_packet_protocol.md)
3. [03_app_rtl_contract.md](03_app_rtl_contract.md)
4. [04_top_level_integration.md](04_top_level_integration.md)
5. [05_clocking_and_cdc.md](05_clocking_and_cdc.md)
6. [06_command_processor_design.md](06_command_processor_design.md)
7. [07_logic_analyzer_core.md](07_logic_analyzer_core.md)
8. [08_host_tooling.md](08_host_tooling.md)
9. [09_verification_plan.md](09_verification_plan.md)
10. [10_bringup_debugging.md](10_bringup_debugging.md)
11. [11_new_app_checklist.md](11_new_app_checklist.md)
12. [12_sigrok_integration.md](12_sigrok_integration.md)

## What Is Fixed

These are RAH integration requirements in this repo:

- RAH packets are 48 bits wide.
- App 0 is the RAH metadata/version app.
- User apps start after the metadata app.
- Incoming app packets arrive through `rah_decoder`.
- Outgoing app packets leave through `rah_encoder`.
- App command packets and response packets are app-defined payloads carried inside RAH frames.
- The host must know the same command/response protocol as the FPGA app.

## What Is An Implementation Choice

These are up to your new app:

- Command numbers.
- Response packet meanings.
- Whether command handling is single-cycle, queued, or pipelined.
- Whether samples are stored in block RAM, DDR, FIFOs, or streamed directly.
- Whether the app uses one clock domain or crosses into a separate app clock.
- Whether readout is one packet per sample, packed samples, pages, or compressed records.
- Whether capture is immediate-only or trigger/pre/post based.

## Current OpenLogicBit Reference Points

Use these files for reference, not as mandatory architecture:

```text
effinity files/rtl/top.v
effinity files/rtl/openlogicbit_rah_app.v
effinity files/rtl/openlogicbit_sample_ram.v
effinity files/rtl/rah_decoder.v
effinity files/rtl/rah_encoder.v
effinity files/rtl/rah_meta_app.v
effinity files/rtl/rah_var_defs.vh
tools/rah_olb_capture.py
tools/verify_counter_vcd.py
tools/test_sampling_rate.py
```
