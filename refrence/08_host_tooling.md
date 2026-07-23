# 08 - Host Tooling

## Purpose

Every RAH app needs matching host software. The FPGA protocol is only half the design.

## Current Host Reference

Use this as a reference:

```text
tools/rah_olb_capture.py
```

It demonstrates:

- RAH app probing.
- Startup stale-response drain.
- Command transactions.
- ACK/ERROR checking.
- Capture configuration.
- Bulk read.
- VCD writing.
- Debug status queries.

## Minimal Host Flow

```text
open RAH client
optional probe app 0
drain stale responses
CMD_RESET
CMD_INFO
configure app
CMD_ARM
poll CMD_STATUS until done
CMD_READ_START
bulk read expected bytes
decode packets
write output file
```

## Transaction Rules

For a control command:

```text
send command packet
read exactly one response packet
verify response type
verify echoed command id
decode value
```

For a bulk command:

```text
send read-start command
read ACK with actual count
bulk read count * packet_size bytes
decode every data packet
```

## Stale Responses

The host should protect itself against stale packets:

- Drain app queue at startup.
- Check echoed command ids.
- Ignore stale errors for old commands when safe.
- Print raw response hex in verbose mode.

## Timeout Handling

Timeouts should say:

- Which app id.
- Which command.
- Whether write was accepted.
- How many bytes/samples were already received.

## VCD Output

For logic analyzer style apps:

- Write one timestamp per accepted sample.
- Use `1e9 / sample_rate` for timestamp step.
- Include all channel bits.
- Do not claim a sample rate that differs from actual accepted samples.

## Sampling-Rate Test

Use:

```text
tools/test_sampling_rate.py
```

It checks:

- VCD sample count.
- VCD timestamp step.
- Measured counter frequencies.
- Pulse anomalies.
- Sequence jumps.

## Assignment

Write a host tool for your new dummy app.

Acceptance criteria:

- Can query app info.
- Can reset app.
- Can read status counters.
- Can run 100 repeated echo commands.
- Times out with clear diagnostics if FPGA stops responding.

