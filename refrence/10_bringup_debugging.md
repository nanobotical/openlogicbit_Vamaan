# 10 - Bringup Debugging

## Purpose

This document lists practical debug steps for RAH app bringup.

## First Checks

Probe app 0:

```sh
sudo python3 tools/rah_olb_capture.py --probe-rah --verbose --samples 16 -o /tmp/probe.vcd
```

If app 0 fails:

- RAH service or MIPI path is broken.
- Do not debug your app yet.

If app 0 works but your app fails:

- App id wiring.
- Command FIFO pop.
- Response FIFO/backpressure.
- App reset.
- CDC bridge.

## Common Failure Signatures

Timeout on first app command:

- App not wired.
- Wrong app id.
- App command FSM stuck.
- RAH command crossing broken.
- App reset held active.

ACKs work, bulk read hangs:

- Stream producer not starting.
- Output backpressure stuck high.
- Response bridge dropping packets.
- Host expected more packets than FPGA will send.

Counter frequencies wrong:

- Wrong sample rate passed to VCD writer.
- Sample divider wrong.
- Capture clock not what you think.
- Hardware is decimating or skipping samples.

Sequence jumps but channel frequencies correct:

- Multi-bit bus coherency issue.
- Pin/output skew.
- Capture timing issue around RAM control.

## Useful Status Counters

Expose these early:

```text
commands_seen
read_remaining
responses_sent
stream_packets_sent
output_stall_count
error_count
overflow_count
```

## Startup Hygiene

Before programming:

```sh
sudo systemctl stop rah.service
```

After programming:

```sh
sudo systemctl start rah.service
```

If responses look stale:

- Use verbose mode.
- Drain stale packets.
- Probe app 0.
- Then probe your app.

## Hardware Isolation

If RAH previously worked and now times out:

- Disconnect unused external adapters.
- Remove externally powered signal sources.
- Check shared grounds.
- Reboot or restart `rah.service` if it reports too many open files.

## Assignment

When your app fails, classify the failure before editing RTL.

Use this order:

1. RAH transport alive?
2. App id responds?
3. Command ACK works?
4. Status counters sane?
5. Stream starts?
6. Stream length correct?
7. Data content correct?
8. Timing report acceptable?

