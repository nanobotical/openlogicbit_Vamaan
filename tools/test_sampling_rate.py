#!/usr/bin/env python3
"""Run a hardware capture and fail if the effective sample rate is wrong."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
CAPTURE_TOOL = ROOT / "tools" / "rah_olb_capture.py"
VERIFY_TOOL = ROOT / "tools" / "verify_counter_vcd.py"
TOOL_VERSION = "2026-07-23.sample-count-check"


def run_command(command: list[str], verbose: bool) -> subprocess.CompletedProcess[str]:
    if verbose:
        print("+ " + " ".join(command), file=sys.stderr)
    return subprocess.run(
        command,
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )


def parse_float_field(report: str, name: str) -> float:
    match = re.search(rf"^{re.escape(name)}=([-+0-9.eE]+)$", report, re.MULTILINE)
    if not match:
        raise ValueError(f"missing {name} in verifier report")
    return float(match.group(1))


def parse_int_field(report: str, name: str) -> int:
    match = re.search(rf"^{re.escape(name)}=([0-9]+)$", report, re.MULTILINE)
    if not match:
        raise ValueError(f"missing {name} in verifier report")
    return int(match.group(1))


def parse_frequency_errors(report: str) -> dict[str, float]:
    errors: dict[str, float] = {}
    pattern = re.compile(r"^\s+(ch\d+/FPGAIO\d+): .* error=([-+0-9.eE]+)%", re.MULTILINE)
    for label, error_text in pattern.findall(report):
        errors[label] = float(error_text)
    return errors


def format_sample_rate(sample_rate: float) -> str:
    if sample_rate >= 1_000_000_000:
        return f"{sample_rate / 1_000_000_000:.6g} GS/s"
    if sample_rate >= 1_000_000:
        return f"{sample_rate / 1_000_000:.6g} MS/s"
    if sample_rate >= 1_000:
        return f"{sample_rate / 1_000:.6g} kS/s"
    return f"{sample_rate:.6g} S/s"


def channels_arg(value: str) -> str:
    if not value:
        raise argparse.ArgumentTypeError("channel list must not be empty")
    return value


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        default=Path("/tmp/olb_sampling_rate_100m.vcd"),
        help="VCD path to create or verify",
    )
    parser.add_argument("--sample-rate", type=float, default=100_000_000.0)
    parser.add_argument("--clock-select", type=int, default=100)
    parser.add_argument("--samples", type=int, default=65536)
    parser.add_argument("--rah-timeout", type=float, default=10.0)
    parser.add_argument("--max-read-bytes", type=int, default=768)
    parser.add_argument(
        "--connected-channels",
        type=channels_arg,
        default="0-7",
        help="driven counter channels passed to verify_counter_vcd.py",
    )
    parser.add_argument(
        "--timestamp-tolerance-pct",
        type=float,
        default=1.0,
        help="allowed VCD timestamp step error percentage",
    )
    parser.add_argument(
        "--frequency-tolerance-pct",
        type=float,
        default=0.5,
        help="allowed measured counter frequency error percentage",
    )
    parser.add_argument(
        "--skip-capture",
        action="store_true",
        help="verify an existing VCD without running rah_olb_capture.py",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="show commands and full child-tool output",
    )
    args = parser.parse_args()

    if args.sample_rate <= 0:
        raise SystemExit("--sample-rate must be positive")
    if args.samples <= 1:
        raise SystemExit("--samples must be greater than 1")
    if args.timestamp_tolerance_pct < 0:
        raise SystemExit("--timestamp-tolerance-pct must be non-negative")
    if args.frequency_tolerance_pct < 0:
        raise SystemExit("--frequency-tolerance-pct must be non-negative")

    if not args.skip_capture:
        capture_cmd = [
            sys.executable,
            str(CAPTURE_TOOL),
            "--rah-timeout",
            f"{args.rah_timeout:g}",
            "--clock-select",
            str(args.clock_select),
            "--sample-rate",
            f"{args.sample_rate:g}",
            "--samples",
            str(args.samples),
            "--trigger-mode",
            "immediate",
            "--read-mode",
            "bulk",
            "--max-read-bytes",
            str(args.max_read_bytes),
            "-o",
            str(args.output),
        ]
        capture = run_command(capture_cmd, args.verbose)
        if args.verbose or capture.returncode != 0:
            print(capture.stdout, end="")
        if capture.returncode != 0:
            return capture.returncode

    verify_cmd = [
        sys.executable,
        str(VERIFY_TOOL),
        str(args.output),
        "--sample-rate",
        f"{args.sample_rate:g}",
        "--connected-channels",
        args.connected_channels,
        "--paste-report",
        "--max-anomalies",
        "12",
        "--max-jumps",
        "12",
        "--window",
        "6",
    ]
    verify = run_command(verify_cmd, args.verbose)
    report = verify.stdout
    if args.verbose or verify.returncode != 0:
        print(report, end="")

    failures: list[str] = []
    try:
        actual_samples = parse_int_field(report, "samples")
        actual_step_ns = parse_float_field(report, "timestamp_step_ns")
        expected_step_ns = parse_float_field(report, "expected_step_ns")
        if actual_samples != args.samples:
            failures.append(
                f"samples={actual_samples}, expected {args.samples}; "
                "capture depth may have been clamped by the FPGA"
            )

        step_error_pct = (
            100.0 * abs(actual_step_ns - expected_step_ns) / expected_step_ns
        )
        if step_error_pct > args.timestamp_tolerance_pct:
            failures.append(
                f"timestamp step {actual_step_ns:g} ns differs from "
                f"{expected_step_ns:g} ns by {step_error_pct:.3f}%"
            )

        for field in ("channel_pulse_anomalies", "counter_glitches", "sequence_jumps"):
            value = parse_int_field(report, field)
            if value != 0:
                failures.append(f"{field}={value}")

        freq_errors = parse_frequency_errors(report)
        if not freq_errors:
            failures.append("no counter frequency measurements found")
        for label, error_pct in sorted(freq_errors.items()):
            if abs(error_pct) > args.frequency_tolerance_pct:
                failures.append(
                    f"{label} frequency error {error_pct:+.3f}% exceeds "
                    f"{args.frequency_tolerance_pct:g}%"
                )
    except ValueError as exc:
        failures.append(str(exc))

    if failures:
        print("OLB_SAMPLING_RATE_TEST_FAIL")
        for failure in failures:
            print(f"  {failure}")
        if verify.returncode == 0:
            print("  verifier exited cleanly, but sampling-rate assertions failed")
        return 2

    print("OLB_SAMPLING_RATE_TEST_PASS")
    print(f"tool_version={TOOL_VERSION}")
    print(f"vcd={args.output}")
    print(f"requested_samples={args.samples}")
    print(f"actual_samples={actual_samples}")
    print(f"sample_rate={format_sample_rate(args.sample_rate)}")
    print(f"timestamp_step_ns={actual_step_ns:g}")
    print(f"expected_step_ns={expected_step_ns:g}")
    print(f"max_frequency_error_pct={max(abs(v) for v in freq_errors.values()):.3f}")
    return verify.returncode


if __name__ == "__main__":
    raise SystemExit(main())
