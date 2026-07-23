# 09 - Verification Plan

## Purpose

A new RAH app should be verified before it is trusted on hardware.

## RTL Unit Tests

Start with app-only testbenches:

- Reset behavior.
- Command decode.
- ACK/ERROR generation.
- Status counters.
- Stream readout length.
- Backpressure handling.

Examples in this repo:

```text
test/tb_openlogicbit_bulk_read.v
test/tb_openlogicbit_response_bridge.v
```

## Integration Tests

Then test top-level behavior:

- App 0 version still works.
- New app id routes correctly.
- New app commands do not appear at other app ids.
- Response path does not drop packets.
- Reset clears stale state.

## Hardware Tests

Suggested order:

1. App 0 version probe.
2. New app `CMD_INFO`.
3. New app `CMD_RESET`.
4. New app `CMD_STATUS`.
5. Small capture or small stream.
6. Full-depth capture.
7. Repeated captures.
8. Long stress loop.

## Logic Analyzer Tests

Use an internal counter first.

Pass criteria:

```text
timestamp_step_ns == expected_step_ns
channel_pulse_anomalies == 0
counter_glitches == 0
sequence_jumps == 0
max_frequency_error_pct near 0
```

## Timing Verification

Do not ignore Efinity timing.

If lab tests pass but STA reports 75 MHz max for a 100 MHz clock:

- Hardware is working in the current conditions.
- It is not signed off for worst-case voltage/temp/process.
- Critical paths must still be shortened or constrained correctly.

## Regression Commands

Syntax check:

```sh
PYTHONPYCACHEPREFIX=/tmp/openlogicbit_pycache python3 -m py_compile tools/*.py
```

Sampling-rate check on an existing VCD:

```sh
python3 tools/test_sampling_rate.py \
  --skip-capture \
  --sample-rate 100000000 \
  --samples 65536 \
  --connected-channels 0-7 \
  -o /tmp/olb_immediate_100m.vcd
```

## Assignment

Create a verification checklist before modifying RTL.

Acceptance criteria:

- Every command has a test.
- Every stream mode has a packet-count test.
- Every CDC bridge has a test with different source/destination clock rates.
- Every reset/abort path is tested during idle and active states.

