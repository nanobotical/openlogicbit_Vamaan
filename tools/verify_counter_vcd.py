#!/usr/bin/env python3
"""Verify an 8-bit binary-counter capture VCD."""

from __future__ import annotations

import argparse
import statistics
from pathlib import Path


EXPECTED_FREQ_HZ = [
    25_000_000.0,
    12_500_000.0,
    6_250_000.0,
    3_125_000.0,
    1_562_500.0,
    781_250.0,
    390_625.0,
    195_312.5,
]

FPGAIO_TO_CHANNEL = {fpgaio: fpgaio - 8 for fpgaio in range(8, 16)}


def expected_half_period_ns(freq_hz: float) -> float:
    return 1_000_000_000.0 / (2.0 * freq_hz)


def parse_int_ranges(text: str, minimum: int, maximum: int, label: str) -> list[int]:
    values: list[int] = []
    seen: set[int] = set()
    for part in text.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            start_text, end_text = part.split("-", 1)
            start = int(start_text, 0)
            end = int(end_text, 0)
            if end < start:
                raise ValueError(f"{label} range {part!r} is backwards")
            expanded = range(start, end + 1)
        else:
            expanded = [int(part, 0)]

        for value in expanded:
            if value < minimum or value > maximum:
                raise ValueError(
                    f"{label} {value} is outside {minimum}..{maximum}"
                )
            if value not in seen:
                values.append(value)
                seen.add(value)

    if not values:
        raise ValueError(f"{label} list is empty")
    return values


def channel_label(channel: int) -> str:
    return f"ch{channel}/FPGAIO{channel + 8}"


def parse_timescale(line: str) -> float:
    parts = line.split()
    if len(parts) < 3:
        return 1.0
    value = float(parts[1])
    unit = parts[2]
    factors = {
        "s": 1_000_000_000.0,
        "ms": 1_000_000.0,
        "us": 1_000.0,
        "ns": 1.0,
        "ps": 0.001,
        "fs": 0.000001,
    }
    return value * factors.get(unit, 1.0)


def parse_channel_name(name: str) -> int | None:
    if name.startswith("ch") and name[2:].isdigit():
        channel = int(name[2:])
    elif name.startswith("D") and name[1:].isdigit():
        channel = int(name[1:])
    else:
        return None

    if 0 <= channel < 8:
        return channel
    return None


def parse_vcd(path: Path) -> tuple[list[int], list[float]]:
    id_to_channel: dict[str, int] = {}
    bus_id: str | None = None
    timescale_ns = 1.0
    current_time = 0
    current_value = 0
    have_value = False
    samples: list[int] = []
    timestamps_ns: list[float] = []

    def process_scalar_change(token: str) -> None:
        nonlocal current_value, have_value

        if len(token) < 2 or token[0] not in "01xXzZ":
            return

        ident = token[1:]
        channel = id_to_channel.get(ident)
        if channel is None:
            return

        if token[0] == "1":
            current_value |= 1 << channel
        elif token[0] == "0":
            current_value &= ~(1 << channel)
        have_value = True

    for raw_line in path.read_text(encoding="ascii", errors="replace").splitlines():
        line = raw_line.strip()
        if not line:
            continue

        if line.startswith("$timescale"):
            timescale_ns = parse_timescale(line)
            continue

        if line.startswith("$var"):
            parts = line.split()
            if len(parts) >= 5:
                width = int(parts[2])
                ident = parts[3]
                name = parts[4]
                channel = parse_channel_name(name)
                if width == 1 and channel is not None:
                    id_to_channel[ident] = channel
                elif width == 8 and name in ("logic_i", "sample_i"):
                    bus_id = ident
            continue

        if line.startswith("#"):
            if have_value:
                samples.append(current_value & 0xFF)
                timestamps_ns.append(current_time * timescale_ns)
            time_and_changes = line[1:].split()
            current_time = int((time_and_changes or ["0"])[0])
            for token in time_and_changes[1:]:
                process_scalar_change(token)
            continue

        if line.startswith("$"):
            continue

        if line[0] in "01xXzZ":
            for token in line.split():
                process_scalar_change(token)
            continue

        if line.startswith("b"):
            parts = line.split()
            if len(parts) != 2:
                continue
            bits = parts[0][1:]
            ident = parts[1]
            if ident == bus_id:
                if any(bit not in "01" for bit in bits):
                    continue
                current_value = int(bits, 2) & 0xFF
                have_value = True

    if have_value:
        samples.append(current_value & 0xFF)
        timestamps_ns.append(current_time * timescale_ns)

    return samples, timestamps_ns


def reconstruct_uniform_samples(
    event_samples: list[int],
    event_timestamps_ns: list[float],
    sample_rate: float,
) -> tuple[list[int], list[float]]:
    if len(event_samples) < 2 or sample_rate <= 0:
        return event_samples, event_timestamps_ns

    expected_step_ns = 1_000_000_000.0 / sample_rate
    actual_step_ns = median_step_ns(event_timestamps_ns)
    if actual_step_ns <= expected_step_ns * 1.5:
        return event_samples, event_timestamps_ns

    start_ns = event_timestamps_ns[0]
    stop_ns = event_timestamps_ns[-1]
    sample_count = int(round((stop_ns - start_ns) / expected_step_ns)) + 1
    if sample_count <= len(event_samples):
        return event_samples, event_timestamps_ns

    samples: list[int] = []
    timestamps_ns: list[float] = []
    event_index = 0
    current_value = event_samples[0]

    for sample_index in range(sample_count):
        timestamp_ns = start_ns + sample_index * expected_step_ns
        while (
            event_index + 1 < len(event_timestamps_ns)
            and event_timestamps_ns[event_index + 1] <= timestamp_ns + expected_step_ns * 1e-6
        ):
            event_index += 1
            current_value = event_samples[event_index]
        samples.append(current_value)
        timestamps_ns.append(timestamp_ns)

    return samples, timestamps_ns


def median_period_ns(edge_times_ns: list[float]) -> float | None:
    if len(edge_times_ns) < 2:
        return None
    periods = [
        edge_times_ns[index] - edge_times_ns[index - 1]
        for index in range(1, len(edge_times_ns))
    ]
    return statistics.median(periods)


def median_step_ns(timestamps_ns: list[float]) -> float:
    if len(timestamps_ns) < 2:
        return 0.0
    return statistics.median(
        timestamps_ns[index] - timestamps_ns[index - 1]
        for index in range(1, len(timestamps_ns))
    )


def compressed_values(samples: list[int]) -> list[tuple[int, int]]:
    if not samples:
        return []
    values = [(0, samples[0])]
    previous = samples[0]
    for index, sample in enumerate(samples[1:], start=1):
        if sample != previous:
            values.append((index, sample))
            previous = sample
    return values


def format_freq(freq_hz: float) -> str:
    if freq_hz >= 1_000_000:
        return f"{freq_hz / 1_000_000:.6g} MHz"
    if freq_hz >= 1_000:
        return f"{freq_hz / 1_000:.6g} kHz"
    return f"{freq_hz:.6g} Hz"


def format_ns(value: float | None) -> str:
    if value is None:
        return "n/a"
    return f"{value:g} ns"


def changed_bits(left: int, right: int) -> list[int]:
    diff = left ^ right
    return [bit for bit in range(8) if diff & (1 << bit)]


def format_changed_bits(left: int, right: int) -> str:
    bits = changed_bits(left, right)
    return "-".join(f"ch{bit}" for bit in bits) if bits else "none"


def channel_runs(
    samples: list[int],
    channel: int,
    step_ns: float,
) -> list[tuple[int, int, int, float]]:
    runs: list[tuple[int, int, int, float]] = []
    start = 0
    bit = (samples[0] >> channel) & 1

    for index, sample in enumerate(samples[1:], start=1):
        next_bit = (sample >> channel) & 1
        if next_bit != bit:
            duration_ns = (index - start) * step_ns
            runs.append((start, index - 1, bit, duration_ns))
            start = index
            bit = next_bit

    duration_ns = (len(samples) - start) * step_ns
    runs.append((start, len(samples) - 1, bit, duration_ns))
    return runs


def median_or_none(values: list[float]) -> float | None:
    if not values:
        return None
    return statistics.median(values)


def format_interval_summary(
    label: str,
    runs: list[tuple[int, int, int, float]],
    timestamps_ns: list[float],
) -> str | None:
    if not runs:
        return None

    times = [timestamps_ns[start] for start, _, _, _ in runs]
    if len(times) < 2:
        return (
            f"{label}_events={len(times)} first={times[0]:g}ns "
            "interval_med=n/a"
        )

    intervals = [times[index] - times[index - 1] for index in range(1, len(times))]
    return (
        f"{label}_events={len(times)} first={times[0]:g}ns last={times[-1]:g}ns "
        f"interval_med={statistics.median(intervals):g}ns "
        f"interval_min={min(intervals):g}ns interval_max={max(intervals):g}ns"
    )


def transition_indices(samples: list[int], channel: int) -> list[int]:
    indices: list[int] = []
    previous = (samples[0] >> channel) & 1
    for index, sample in enumerate(samples[1:], start=1):
        bit = (sample >> channel) & 1
        if bit != previous:
            indices.append(index)
            previous = bit
    return indices


def format_transition_interval_summary(
    indices: list[int],
    timestamps_ns: list[float],
) -> str:
    if not indices:
        return "first=n/a last=n/a interval_med=n/a"
    times = [timestamps_ns[index] for index in indices]
    if len(times) < 2:
        return f"first={times[0]:g}ns last={times[0]:g}ns interval_med=n/a"
    intervals = [times[index] - times[index - 1] for index in range(1, len(times))]
    return (
        f"first={times[0]:g}ns last={times[-1]:g}ns "
        f"interval_med={statistics.median(intervals):g}ns "
        f"interval_min={min(intervals):g}ns interval_max={max(intervals):g}ns"
    )


def report_raw_input_activity(
    samples: list[int],
    timestamps_ns: list[float],
    channels: list[int],
    connected_channels: set[int],
    step_ns: float,
    max_events: int,
) -> None:
    print()
    print("raw input activity report:")
    floating_transition_total = 0
    connected_transition_total = 0

    for channel in channels:
        connected = channel in connected_channels
        status = "connected" if connected else "floating"
        transitions = transition_indices(samples, channel)
        runs = channel_runs(samples, channel, step_ns)
        high_samples = sum(1 for sample in samples if (sample >> channel) & 1)
        duty_pct = 100.0 * high_samples / len(samples)
        run_durations = [duration for _, _, _, duration in runs[1:-1]]
        if connected:
            connected_transition_total += len(transitions)
        else:
            floating_transition_total += len(transitions)

        print(
            f"  {channel_label(channel)} status={status} "
            f"transitions={len(transitions)} duty={duty_pct:6.2f}% "
            f"min_pulse={format_ns(min(run_durations, default=None))} "
            f"max_pulse={format_ns(max(run_durations, default=None))} "
            f"{format_transition_interval_summary(transitions, timestamps_ns)}"
        )
        for index in transitions[:max_events]:
            previous = (samples[index - 1] >> channel) & 1
            current = (samples[index] >> channel) & 1
            print(
                f"    edge t={timestamps_ns[index]:g}ns sample={index} "
                f"{previous}->{current}"
            )

    print(f"floating_transition_total={floating_transition_total}")
    print(f"connected_transition_total={connected_transition_total}")


def report_cross_channel_transitions(
    samples: list[int],
    timestamps_ns: list[float],
    channels: list[int],
    max_events: int,
    window: int,
) -> None:
    mask = sum(1 << channel for channel in channels)
    event_counts: dict[str, int] = {}
    events: list[tuple[int, int, int]] = []

    previous = samples[0] & mask
    for index, sample in enumerate(samples[1:], start=1):
        value = sample & mask
        if value == previous:
            continue
        diff = value ^ previous
        group = format_changed_bits(0, diff)
        event_counts[group] = event_counts.get(group, 0) + 1
        events.append((index, previous, value))
        previous = value

    print()
    print("cross-channel transition report:")
    print(f"analyzed_mask=0x{mask:02x}")
    print(f"cross_channel_events={len(events)}")
    if event_counts:
        groups = sorted(event_counts.items(), key=lambda item: (-item[1], item[0]))
        print(
            "changed_groups="
            + ", ".join(f"{group}:{count}" for group, count in groups)
        )
    if len(events) > 1:
        intervals = [
            timestamps_ns[events[index][0]] - timestamps_ns[events[index - 1][0]]
            for index in range(1, len(events))
        ]
        print(
            f"event_interval_med={statistics.median(intervals):g} ns "
            f"min={min(intervals):g} ns max={max(intervals):g} ns"
        )

    for sample_index, previous_value, value in events[:max_events]:
        print(
            f"  t={timestamps_ns[sample_index]:g} ns sample={sample_index}: "
            f"0x{previous_value:02x} -> 0x{value:02x}; "
            f"changed={format_changed_bits(previous_value, value)}"
        )
        if window:
            print_sample_window([sample & mask for sample in samples], timestamps_ns, sample_index, window)


def report_channel_anomalies(
    samples: list[int],
    timestamps_ns: list[float],
    channel: int,
    expected_freq_hz: float,
    step_ns: float,
    tolerance: float,
    max_anomalies: int,
) -> int:
    runs = channel_runs(samples, channel, step_ns)
    internal_runs = runs[1:-1] if len(runs) > 2 else []
    expected_half_ns = expected_half_period_ns(expected_freq_hz)
    min_ok_ns = expected_half_ns * (1.0 - tolerance)
    max_ok_ns = expected_half_ns * (1.0 + tolerance)

    high_durations = [duration for _, _, bit, duration in internal_runs if bit]
    low_durations = [duration for _, _, bit, duration in internal_runs if not bit]
    high_samples = sum(1 for sample in samples if (sample >> channel) & 1)
    duty_pct = 100.0 * high_samples / len(samples)

    short_runs = [
        run for run in internal_runs
        if run[3] < min_ok_ns
    ]
    long_runs = [
        run for run in internal_runs
        if run[3] > max_ok_ns
    ]
    min_pulse_ns = min((run[3] for run in internal_runs), default=None)
    max_pulse_ns = max((run[3] for run in internal_runs), default=None)

    print(
        f"  {channel_label(channel)}: duty={duty_pct:6.2f}% "
        f"expected_half={expected_half_ns:g} ns "
        f"high_med={format_ns(median_or_none(high_durations))} "
        f"low_med={format_ns(median_or_none(low_durations))} "
        f"min={format_ns(min_pulse_ns)} max={format_ns(max_pulse_ns)} "
        f"short={len(short_runs)} long={len(long_runs)}"
    )

    for summary in (
        format_interval_summary("short", short_runs, timestamps_ns),
        format_interval_summary("long", long_runs, timestamps_ns),
    ):
        if summary is not None:
            print(f"    {summary}")

    anomalies = short_runs + long_runs
    for start, end, bit, duration_ns in anomalies[:max_anomalies]:
        kind = "short" if duration_ns < min_ok_ns else "long"
        print(
            f"    {kind} pulse: t={timestamps_ns[start]:g} ns "
            f"samples={start}..{end} value={bit} duration={duration_ns:g} ns"
        )

    return len(anomalies)


def print_sample_window(
    samples: list[int],
    timestamps_ns: list[float],
    center_sample: int,
    radius: int,
) -> None:
    start = max(0, center_sample - radius)
    stop = min(len(samples) - 1, center_sample + radius)
    print(f"    window samples={start}..{stop}:")
    previous = samples[start - 1] if start > 0 else None
    for sample_index in range(start, stop + 1):
        value = samples[sample_index]
        if previous is None:
            changed = "start"
        else:
            changed = format_changed_bits(previous, value)
        print(
            f"      t={timestamps_ns[sample_index]:g} ns "
            f"sample={sample_index:>7} value=0x{value:02x} "
            f"bits={value:08b} changed={changed}"
        )
        previous = value


def selected_channels_from_args(args: argparse.Namespace) -> list[int]:
    if args.fpgaio:
        try:
            fpgaio_values = parse_int_ranges(args.fpgaio, 8, 15, "FPGAIO")
        except ValueError as exc:
            raise SystemExit(str(exc)) from exc
        return [FPGAIO_TO_CHANNEL[value] for value in fpgaio_values]

    if args.channels:
        try:
            return parse_int_ranges(args.channels, 0, 7, "channel")
        except ValueError as exc:
            raise SystemExit(str(exc)) from exc

    return list(range(8))


def connected_channels_from_args(
    args: argparse.Namespace,
    selected_channels: list[int],
) -> set[int]:
    if args.connected_fpgaio:
        try:
            fpgaio_values = parse_int_ranges(
                args.connected_fpgaio,
                8,
                15,
                "connected FPGAIO",
            )
        except ValueError as exc:
            raise SystemExit(str(exc)) from exc
        return {FPGAIO_TO_CHANNEL[value] for value in fpgaio_values}

    if args.connected_channels:
        try:
            return set(
                parse_int_ranges(args.connected_channels, 0, 7, "connected channel")
            )
        except ValueError as exc:
            raise SystemExit(str(exc)) from exc

    return set(selected_channels)


def print_masked_transition_report(
    samples: list[int],
    timestamps_ns: list[float],
    channels: list[int],
    max_events: int,
    window: int,
) -> None:
    mask = sum(1 << channel for channel in channels)
    masked_samples = [sample & mask for sample in samples]
    changes = compressed_values(masked_samples)
    group_counts: dict[str, int] = {}

    for index in range(1, len(changes)):
        _, previous_value = changes[index - 1]
        _, value = changes[index]
        group = format_changed_bits(previous_value, value)
        group_counts[group] = group_counts.get(group, 0) + 1

    print()
    print("masked transition report:")
    print(f"selected_mask=0x{mask:02x}")
    print(f"masked_transitions={max(0, len(changes) - 1)}")
    if group_counts:
        groups = sorted(group_counts.items(), key=lambda item: (-item[1], item[0]))
        print(
            "transition_groups="
            + ", ".join(f"{group}:{count}" for group, count in groups)
        )

    if len(changes) > 2:
        change_times = [timestamps_ns[sample_index] for sample_index, _ in changes[1:]]
        intervals = [
            change_times[index] - change_times[index - 1]
            for index in range(1, len(change_times))
        ]
        if intervals:
            print(
                f"transition_interval_med={statistics.median(intervals):g} ns "
                f"min={min(intervals):g} ns max={max(intervals):g} ns"
            )

    for index in range(1, min(len(changes), max_events + 1)):
        sample_index, value = changes[index]
        previous_value = changes[index - 1][1]
        print(
            f"  t={timestamps_ns[sample_index]:g} ns sample={sample_index}: "
            f"0x{previous_value:02x} -> 0x{value:02x}; "
            f"changed={format_changed_bits(previous_value, value)}"
        )
        if window:
            print_sample_window(masked_samples, timestamps_ns, sample_index, window)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vcd", type=Path)
    parser.add_argument("--sample-rate", type=float, default=100_000_000.0)
    parser.add_argument(
        "--channels",
        help="comma/range list of analyzer channels to analyze, e.g. 5,6,7",
    )
    parser.add_argument(
        "--fpgaio",
        help="comma/range list of FPGAIO pins 8..15 to analyze, e.g. 13,14,15",
    )
    parser.add_argument(
        "--connected-channels",
        help="comma/range list of channels that are physically driven",
    )
    parser.add_argument(
        "--connected-fpgaio",
        help="comma/range list of FPGAIO pins that are physically driven",
    )
    parser.add_argument(
        "--paste-report",
        action="store_true",
        help="wrap output in markers and include only paste-friendly diagnostics",
    )
    parser.add_argument("--max-jumps", type=int, default=32)
    parser.add_argument(
        "--max-anomalies",
        type=int,
        default=16,
        help="maximum pulse anomalies to print per channel",
    )
    parser.add_argument(
        "--tolerance",
        type=float,
        default=0.25,
        help="allowed fractional pulse-width error for glitch detection",
    )
    parser.add_argument(
        "--window",
        type=int,
        default=4,
        help="samples shown before/after each printed sequence jump",
    )
    args = parser.parse_args()

    samples, timestamps_ns = parse_vcd(args.vcd)
    samples, timestamps_ns = reconstruct_uniform_samples(
        samples,
        timestamps_ns,
        args.sample_rate,
    )
    if len(samples) < 2:
        raise SystemExit("not enough VCD samples found")
    if args.tolerance < 0:
        raise SystemExit("--tolerance must be non-negative")
    if args.window < 0:
        raise SystemExit("--window must be non-negative")
    if args.max_jumps < 0:
        raise SystemExit("--max-jumps must be non-negative")
    if args.max_anomalies < 0:
        raise SystemExit("--max-anomalies must be non-negative")

    selected_channels = selected_channels_from_args(args)
    connected_channels = connected_channels_from_args(args, selected_channels)
    unknown_connected = connected_channels.difference(selected_channels)
    if unknown_connected:
        unknown = ",".join(str(channel) for channel in sorted(unknown_connected))
        raise SystemExit(f"connected channel(s) not selected for analysis: {unknown}")

    expected_step_ns = 1_000_000_000.0 / args.sample_rate
    actual_step_ns = median_step_ns(timestamps_ns)
    duration_ns = timestamps_ns[-1] - timestamps_ns[0]

    if args.paste_report:
        print("OLB_COUNTER_DEBUG_REPORT_BEGIN")
        print(f"vcd={args.vcd}")
        print(
            "analyzed_channels="
            + ",".join(channel_label(channel) for channel in selected_channels)
        )
        print(
            "connected_channels="
            + ",".join(channel_label(channel) for channel in sorted(connected_channels))
        )
        floating_channels = [
            channel for channel in selected_channels
            if channel not in connected_channels
        ]
        print(
            "floating_channels="
            + ",".join(channel_label(channel) for channel in floating_channels)
        )

    print(f"samples={len(samples)}")
    print(f"timestamp_step_ns={actual_step_ns:g}")
    print(f"expected_step_ns={expected_step_ns:g}")
    print(f"duration_ns={duration_ns:g}")
    if abs(actual_step_ns - expected_step_ns) > max(0.01, expected_step_ns * 0.01):
        print("WARNING: VCD timestamp step does not match requested sample rate")

    report_raw_input_activity(
        samples,
        timestamps_ns,
        selected_channels,
        connected_channels,
        actual_step_ns,
        args.max_anomalies,
    )
    report_cross_channel_transitions(
        samples,
        timestamps_ns,
        selected_channels,
        args.max_jumps,
        args.window,
    )

    counter_channels = [
        channel for channel in selected_channels
        if channel in connected_channels
    ]
    print()
    print("connected counter frequency check:")
    for channel in counter_channels:
        expected_freq_hz = EXPECTED_FREQ_HZ[channel]
        previous = (samples[0] >> channel) & 1
        rising_edges: list[float] = []
        for index, sample in enumerate(samples[1:], start=1):
            bit = (sample >> channel) & 1
            if previous == 0 and bit == 1:
                rising_edges.append(timestamps_ns[index])
            previous = bit

        period_ns = median_period_ns(rising_edges)
        if period_ns is None or period_ns == 0:
            print(f"  {channel_label(channel)}: insufficient rising edges")
            continue
        measured_freq_hz = 1_000_000_000.0 / period_ns
        error_pct = 100.0 * (measured_freq_hz - expected_freq_hz) / expected_freq_hz
        print(
            f"  {channel_label(channel)}: measured={format_freq(measured_freq_hz):>12} "
            f"expected={format_freq(expected_freq_hz):>12} error={error_pct:+.3f}% "
            f"median_period_ns={period_ns:g}"
        )

    print()
    print("connected counter pulse/duty anomaly check:")
    channel_anomalies = 0
    for channel in counter_channels:
        expected_freq_hz = EXPECTED_FREQ_HZ[channel]
        channel_anomalies += report_channel_anomalies(
            samples,
            timestamps_ns,
            channel,
            expected_freq_hz,
            actual_step_ns,
            args.tolerance,
            args.max_anomalies,
        )

    jumps: list[tuple[int, int, int, int]] = []
    full_counter_selected = counter_channels == list(range(8))
    if full_counter_selected:
        print()
        print("counter sequence check:")
        changes = compressed_values(samples)
        for index in range(1, len(changes)):
            sample_index, value = changes[index]
            previous_value = changes[index - 1][1]
            expected = (previous_value + 1) & 0xFF
            if value != expected:
                jumps.append((sample_index, previous_value, value, expected))

        print(f"compressed_transitions={max(0, len(changes) - 1)}")
    else:
        print_masked_transition_report(
            samples,
            timestamps_ns,
            counter_channels,
            args.max_jumps,
            args.window,
        )

    print(f"channel_pulse_anomalies={channel_anomalies}")
    if full_counter_selected:
        print(f"counter_glitches={len(jumps)}")
        print(f"sequence_jumps={len(jumps)}")
        jump_bit_counts = [0] * 8
        for _, previous_value, value, expected in jumps:
            involved = changed_bits(previous_value, value) + changed_bits(expected, value)
            for bit in set(involved):
                jump_bit_counts[bit] += 1
        print(
            "sequence_jump_bit_counts="
            + ", ".join(f"ch{bit}:{count}" for bit, count in enumerate(jump_bit_counts))
        )
        for sample_index, previous_value, value, expected in jumps[: args.max_jumps]:
            print(
                f"  t={timestamps_ns[sample_index]:g} ns sample={sample_index}: "
                f"0x{previous_value:02x} -> 0x{value:02x}, expected 0x{expected:02x}; "
                f"observed_changed={format_changed_bits(previous_value, value)} "
                f"unexpected_vs_expected={format_changed_bits(expected, value)}"
            )
            if args.window:
                print_sample_window(samples, timestamps_ns, sample_index, args.window)
    else:
        print("counter_glitches=n/a")
        print("sequence_jumps=n/a")
        print("note=full 8-bit counter sequence skipped because only selected channels are connected")

    if channel_anomalies:
        print()
        print(
            "Pulse anomalies mean a channel changed too early or too late for "
            "the expected binary-counter half-period. Short pulses are glitches; "
            "long pulses are missed or delayed edges."
        )

    if full_counter_selected and jumps:
        print()
        print(
            "Sequence jumps mean the 8-bit bus was not captured as a coherent "
            "binary count. If per-channel frequencies are correct, this is usually "
            "pin/output skew or an asynchronous bus issue, not a VCD timestamp issue."
        )
    if args.paste_report:
        print("OLB_COUNTER_DEBUG_REPORT_END")

    if jumps or channel_anomalies:
        return 2

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
