# 07 - Logic Analyzer Core

## Purpose

This document describes the reusable architecture of a logic analyzer, independent of the current OpenLogicBit implementation.

## Subsystems

Sampling pipeline:

- Captures input pins.
- Optionally synchronizes or registers inputs.
- Produces one accepted sample per sample tick.

Sample tick generator:

- Converts app clock cycles into sample accept pulses.
- Supports full-rate and divided-rate sampling.

Capture controller:

- Arms capture.
- Counts accepted samples.
- Stops capture.
- Reports done/overflow/error state.

Trigger engine:

- Detects events on sampled input.
- Can support immediate, level, edge, value, or sequence triggers.

Memory writer:

- Writes accepted samples into RAM/FIFO/DDR.
- Keeps write enable/address/data on registered paths.

Readout engine:

- Reads stored samples.
- Produces RAH response packets.
- Supports single-sample, bulk, page, or packed output.

## Immediate Capture

Simplest useful mode:

```text
ARM
  -> write N samples
  -> DONE
  -> host reads N samples
```

This is the best first hardware test.

## Triggered Capture

Triggered mode requires more design choices:

- Are pre-trigger samples kept in a circular buffer?
- Is the trigger sample included?
- What if trigger happens before enough pre-trigger history exists?
- Can trigger be re-armed automatically?
- What happens if no trigger arrives?

## Circular Buffer Design

For pre-trigger capture:

```text
write_ptr advances every accepted sample
valid_samples counts up to depth
trigger_ptr records where trigger occurred
post_remaining counts down after trigger
```

Avoid doing this every cycle:

```text
write_ptr - pre_samples
```

Instead compute reconstruction pointers at readout time or precompute registered values.

## Timing Rules

Final RAM write path should look like:

```text
registered write_enable -> RAM WE
registered address      -> RAM address
registered sample data  -> RAM data
```

Avoid:

```text
wide compare -> state decode -> mux -> bank select -> RAM enable
```

## Current Known-Good Test

The current internal counter test validates:

- 100 MS/s timestamp spacing.
- Effective sample cadence.
- RAM write/read coherency.
- RAH bulk readout.

It does not prove:

- External asynchronous bus coherency.
- Timing closure over all process/voltage/temperature corners.
- Long continuous capture without drop.

## Assignment

Design your own analyzer core.

Functional requirements:

- Configurable sample count.
- Immediate capture.
- Capture done status.
- Bulk readout.
- Reset and abort.

Acceptance criteria:

- Captures an internal counter with zero sequence jumps.
- Reports actual max depth.
- Host can read all samples without timeout.
- Sample count in VCD equals requested count unless the host intentionally clamps.

