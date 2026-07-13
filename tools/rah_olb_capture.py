#!/usr/bin/env python3
"""Capture Vaaman OpenLogicBit RAH samples and write a PulseView-readable VCD."""

from __future__ import annotations

import argparse
import ctypes
import ctypes.util
import contextlib
import signal
import sys
import time
from pathlib import Path


VERSION_APP_ID = 0
APP_ID = 1
PACKET_LEN = 6
MAX_RAH_TRANSFER_BYTES = 100_663_278

CMD_INFO = 0x01
CMD_SET_DIV = 0x10
CMD_SET_COUNT = 0x11
CMD_ARM = 0x20
CMD_STATUS = 0x30
CMD_READ = 0x40
CMD_READ_START = 0x41

RESP_ACK = 0x80
RESP_INFO = 0x81
RESP_STATUS = 0x82
RESP_ERROR = 0x7F
RESP_SAMPLE = 0xA0


class RahClient:
    def __init__(self) -> None:
        self._pyrah = None
        self._librah = None

        try:
            import pyrah  # type: ignore

            self._pyrah = pyrah
            return
        except Exception:
            pass

        libname = ctypes.util.find_library("rah") or "librah.so"
        try:
            librah = ctypes.CDLL(libname)
        except OSError as exc:
            raise RuntimeError(
                "Could not load pyrah or librah. Install rah-service/librah on Vaaman."
            ) from exc

        librah.rah_write.argtypes = [ctypes.c_uint8, ctypes.c_void_p, ctypes.c_ulong]
        librah.rah_write.restype = ctypes.c_int
        librah.rah_read.argtypes = [ctypes.c_uint8, ctypes.c_void_p, ctypes.c_ulong]
        librah.rah_read.restype = ctypes.c_int
        librah.rah_clear_buffer.argtypes = [ctypes.c_uint8]
        librah.rah_clear_buffer.restype = ctypes.c_int
        self._librah = librah

    def clear(self, app_id: int) -> None:
        if self._pyrah is not None:
            clear = getattr(self._pyrah, "rah_clear_buffer", None)
            if clear is not None:
                clear(app_id)
            return

        ret = self._librah.rah_clear_buffer(app_id)
        if ret < 0:
            raise RuntimeError(f"rah_clear_buffer({app_id}) failed with {ret}")

    def write(self, app_id: int, data: bytes) -> None:
        if not data:
            self._write_once(app_id, data)
            return

        for offset in range(0, len(data), MAX_RAH_TRANSFER_BYTES):
            self._write_once(app_id, data[offset : offset + MAX_RAH_TRANSFER_BYTES])

    def _write_once(self, app_id: int, data: bytes) -> None:
        if self._pyrah is not None:
            self._pyrah.rah_write(app_id, data)
            return

        buf = ctypes.create_string_buffer(data, len(data))
        ret = self._librah.rah_write(app_id, ctypes.byref(buf), len(data))
        if ret < 0:
            raise RuntimeError(f"rah_write({app_id}) failed with {ret}")

    def read(self, app_id: int, length: int) -> bytes:
        if self._pyrah is not None:
            data = self._pyrah.rah_read(app_id, length)
            return bytes(data)

        buf = ctypes.create_string_buffer(length)
        ret = self._librah.rah_read(app_id, ctypes.byref(buf), length)
        if ret < 0:
            raise RuntimeError(f"rah_read({app_id}) failed with {ret}")
        return bytes(buf.raw)


class RahTimeout:
    def __init__(self, seconds: float) -> None:
        self._seconds = seconds
        self._previous_handler = None

    def __enter__(self) -> None:
        if self._seconds <= 0:
            return
        self._previous_handler = signal.getsignal(signal.SIGALRM)
        signal.signal(signal.SIGALRM, self._handle_timeout)
        signal.setitimer(signal.ITIMER_REAL, self._seconds)

    def __exit__(self, exc_type, exc, tb) -> None:
        if self._seconds <= 0:
            return
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, self._previous_handler)

    def _handle_timeout(self, signum, frame) -> None:
        raise TimeoutError(f"RAH transaction timed out after {self._seconds:.1f}s")


def packet(command: int, value: int = 0, arg: int = 0) -> bytes:
    return bytes(
        [
            command & 0xFF,
            arg & 0xFF,
            (value >> 24) & 0xFF,
            (value >> 16) & 0xFF,
            (value >> 8) & 0xFF,
            value & 0xFF,
        ]
    )


def be32(data: bytes, offset: int = 2) -> int:
    return int.from_bytes(data[offset : offset + 4], "big")


def timeout_hint(app_id: int, phase: str) -> str:
    if phase == "write":
        return (
            f"RAH write timed out for app_id={app_id}. This happened before any "
            "OpenLogicBit response could be read; Linux/librah did not acknowledge "
            "the outgoing packet. Check that FPGA communication is enabled, the "
            "RAH-capable bitstream is loaded, and rah.service is using the active "
            "DRM connector."
        )
    return (
        f"RAH read timed out for app_id={app_id}. The outgoing packet was accepted, "
        "but no response packet arrived from that FPGA app. Check the app id and "
        "FPGA-side RAH app wiring."
    )


def transact(
    rah: RahClient,
    app_id: int,
    command: int,
    value: int = 0,
    arg: int = 0,
    timeout_s: float = 3.0,
    verbose: bool = False,
    allow_error: bool = False,
    expected_response: int | None = None,
    expected_ack_cmd: int | None = None,
) -> bytes:
    if verbose:
        print(f"RAH write app={app_id} cmd=0x{command:02x} value={value}", file=sys.stderr)
    try:
        with RahTimeout(timeout_s):
            rah.write(app_id, packet(command, value, arg))
    except TimeoutError as exc:
        raise TimeoutError(
            f"{timeout_hint(app_id, 'write')} Command was 0x{command:02x}."
        ) from exc

    deadline = time.monotonic() + timeout_s
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError(
                f"{timeout_hint(app_id, 'read')} Command was 0x{command:02x}."
            )

        try:
            with RahTimeout(remaining):
                if verbose:
                    print(f"RAH read app={app_id} len={PACKET_LEN}", file=sys.stderr)
                response = rah.read(app_id, PACKET_LEN)
        except TimeoutError as exc:
            raise TimeoutError(
                f"{timeout_hint(app_id, 'read')} Command was 0x{command:02x}."
            ) from exc

        if len(response) != PACKET_LEN:
            raise RuntimeError(f"short RAH response: expected 6 bytes, got {len(response)}")
        if verbose:
            print(f"RAH response app={app_id} data={response.hex()}", file=sys.stderr)
        if response[0] == RESP_ERROR:
            if allow_error:
                return response
            raise RuntimeError(
                f"FPGA rejected command 0x{response[1]:02x} with error 0x{response[5]:02x}"
            )
        if expected_response is None:
            return response
        if response[0] == expected_response:
            if expected_ack_cmd is None or response[1] == expected_ack_cmd:
                return response
        if verbose:
            print(
                f"discarding stale response 0x{response[0]:02x} while waiting "
                f"for 0x{expected_response:02x}",
                file=sys.stderr,
            )


def probe_rah(rah: RahClient, timeout_s: float, verbose: bool) -> None:
    print("probing RAH version app at app_id=0", file=sys.stderr, flush=True)
    with contextlib.suppress(Exception):
        rah.clear(VERSION_APP_ID)
    response = transact(
        rah,
        VERSION_APP_ID,
        0,
        timeout_s=timeout_s,
        verbose=verbose,
        allow_error=True,
    )
    print(f"app_id=0 response: {response.hex()}", file=sys.stderr)


def drain_stale_responses(
    rah: RahClient,
    app_id: int,
    read_timeout_s: float = 0.05,
    max_packets: int = 64,
    verbose: bool = False,
) -> int:
    drained = 0
    while drained < max_packets:
        try:
            with RahTimeout(read_timeout_s):
                response = rah.read(app_id, PACKET_LEN)
        except TimeoutError:
            break

        drained += 1
        if verbose:
            print(
                f"drained stale response app={app_id} data={response.hex()}",
                file=sys.stderr,
            )

    return drained


def wait_done(rah: RahClient, app_id: int, timeout_s: float, rah_timeout_s: float, verbose: bool) -> int:
    deadline = time.monotonic() + timeout_s
    while True:
        status = transact(
            rah,
            app_id,
            CMD_STATUS,
            timeout_s=rah_timeout_s,
            verbose=verbose,
            expected_response=RESP_STATUS,
        )
        flags = status[1]
        captured = be32(status)
        if flags & 0x02:
            return captured
        if time.monotonic() > deadline:
            raise TimeoutError(f"capture did not complete within {timeout_s:.1f}s")
        time.sleep(0.01)


def read_samples(rah: RahClient, app_id: int, count: int, rah_timeout_s: float, verbose: bool) -> list[int]:
    samples: list[int] = []
    for index in range(count):
        try:
            response = transact(
                rah,
                app_id,
                CMD_READ,
                timeout_s=rah_timeout_s,
                verbose=verbose,
                expected_response=RESP_SAMPLE,
            )
        except TimeoutError as exc:
            raise TimeoutError(
                f"{exc} Timeout happened while reading sample {index + 1}/{count}."
            ) from exc
        samples.append(int.from_bytes(response[1:6], "big"))
        if (index + 1) % 1024 == 0:
            print(f"read {index + 1}/{count} samples", file=sys.stderr)
    return samples


def read_exact(
    rah: RahClient,
    app_id: int,
    total_len: int,
    max_chunk_len: int,
    timeout_s: float,
    verbose: bool,
) -> bytes:
    chunks: list[bytes] = []
    remaining = total_len
    while remaining:
        chunk_len = min(remaining, max_chunk_len)
        if verbose:
            print(f"RAH bulk read app={app_id} len={chunk_len}", file=sys.stderr)
        try:
            with RahTimeout(timeout_s):
                chunk = rah.read(app_id, chunk_len)
        except TimeoutError as exc:
            have = total_len - remaining
            raise TimeoutError(
                f"{timeout_hint(app_id, 'read')} Bulk read received {have}/{total_len} bytes."
            ) from exc
        if len(chunk) != chunk_len:
            have = total_len - remaining + len(chunk)
            raise RuntimeError(
                f"short RAH bulk read: expected {chunk_len} bytes, got {len(chunk)} "
                f"({have}/{total_len} total)"
            )
        chunks.append(chunk)
        remaining -= chunk_len
        print(f"read {total_len - remaining}/{total_len} bytes", file=sys.stderr)
    return b"".join(chunks)


def read_samples_bulk(
    rah: RahClient,
    app_id: int,
    count: int,
    rah_timeout_s: float,
    max_read_bytes: int,
    verbose: bool,
) -> list[int]:
    start = transact(
        rah,
        app_id,
        CMD_READ_START,
        timeout_s=rah_timeout_s,
        verbose=verbose,
        allow_error=True,
        expected_response=RESP_ACK,
        expected_ack_cmd=CMD_READ_START,
    )
    if start[0] == RESP_ERROR:
        raise RuntimeError(
            f"FPGA rejected bulk read command 0x{start[1]:02x} with error 0x{start[5]:02x}"
        )

    total_len = count * PACKET_LEN
    raw = read_exact(
        rah,
        app_id,
        total_len,
        max_read_bytes,
        rah_timeout_s,
        verbose,
    )

    samples: list[int] = []
    for offset in range(0, len(raw), PACKET_LEN):
        response = raw[offset : offset + PACKET_LEN]
        if response[0] != RESP_SAMPLE:
            raise RuntimeError(
                f"unexpected packet at sample {offset // PACKET_LEN + 1}: {response.hex()}"
            )
        samples.append(int.from_bytes(response[1:6], "big"))
    return samples


def vcd_id(index: int) -> str:
    chars = []
    value = index
    while True:
        chars.append(chr(33 + (value % 94)))
        value //= 94
        if value == 0:
            return "".join(chars)


def write_vcd(path: Path, samples: list[int], channels: int, sample_rate: float) -> None:
    step_ns = max(1, round(1_000_000_000 / sample_rate))
    ids = [vcd_id(i) for i in range(channels)]

    with path.open("w", encoding="ascii") as f:
        f.write("$timescale 1 ns $end\n")
        f.write("$scope module logic $end\n")
        for channel in range(channels):
            f.write(f"$var wire 1 {ids[channel]} ch{channel} $end\n")
        f.write("$upscope $end\n")
        f.write("$enddefinitions $end\n")

        previous = None
        for index, sample in enumerate(samples):
            f.write(f"#{index * step_ns}\n")
            changed = sample if previous is None else sample ^ previous
            for channel in range(channels):
                if previous is None or (changed & (1 << channel)):
                    bit = 1 if sample & (1 << channel) else 0
                    f.write(f"{bit}{ids[channel]}\n")
            previous = sample


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-a", "--app-id", type=int, default=APP_ID)
    parser.add_argument("-o", "--output", type=Path, default=Path("capture.vcd"))
    parser.add_argument("-n", "--samples", type=int, default=0, help="0 means maximum FPGA depth")
    parser.add_argument("--fpga-clock", type=float, default=100_000_000.0)
    parser.add_argument("--sample-rate", type=float, default=10_000_000.0)
    parser.add_argument("--timeout", type=float, default=10.0)
    parser.add_argument("--rah-timeout", type=float, default=3.0)
    parser.add_argument(
        "--legacy-read",
        action="store_true",
        help="read samples with one command/response per sample instead of bulk readout",
    )
    parser.add_argument(
        "--max-read-bytes",
        type=int,
        default=MAX_RAH_TRANSFER_BYTES,
        help="maximum bytes to request in one rah_read call",
    )
    parser.add_argument(
        "--probe-rah",
        action="store_true",
        help="probe built-in RAH app_id 0 before running the logic capture",
    )
    parser.add_argument(
        "--drain-timeout",
        type=float,
        default=0.05,
        help="seconds to wait for stale app responses during startup drain",
    )
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args()

    if args.sample_rate <= 0 or args.fpga_clock <= 0:
        raise SystemExit("sample rates must be positive")
    if args.max_read_bytes < PACKET_LEN:
        raise SystemExit("--max-read-bytes must be at least 6")

    divider = max(0, round(args.fpga_clock / args.sample_rate) - 1)
    actual_rate = args.fpga_clock / (divider + 1)

    rah = RahClient()
    if args.probe_rah:
        probe_rah(rah, args.rah_timeout, args.verbose)

    print("clearing RAH receive buffer", file=sys.stderr, flush=True)
    rah.clear(args.app_id)
    drained = drain_stale_responses(
        rah,
        args.app_id,
        read_timeout_s=args.drain_timeout,
        verbose=args.verbose,
    )
    if drained:
        print(f"drained {drained} stale app response(s)", file=sys.stderr, flush=True)

    print("requesting FPGA capture info", file=sys.stderr, flush=True)
    info = transact(
        rah,
        args.app_id,
        CMD_INFO,
        timeout_s=args.rah_timeout,
        verbose=args.verbose,
        expected_response=RESP_INFO,
    )
    channels = info[1]
    max_depth = be32(info)
    sample_count = max_depth if args.samples == 0 else min(args.samples, max_depth)

    print(f"configuring {channels} channels, {sample_count} samples", file=sys.stderr, flush=True)
    transact(
        rah,
        args.app_id,
        CMD_SET_DIV,
        divider,
        timeout_s=args.rah_timeout,
        verbose=args.verbose,
        expected_response=RESP_ACK,
        expected_ack_cmd=CMD_SET_DIV,
    )
    transact(
        rah,
        args.app_id,
        CMD_SET_COUNT,
        sample_count,
        timeout_s=args.rah_timeout,
        verbose=args.verbose,
        expected_response=RESP_ACK,
        expected_ack_cmd=CMD_SET_COUNT,
    )
    transact(
        rah,
        args.app_id,
        CMD_ARM,
        timeout_s=args.rah_timeout,
        verbose=args.verbose,
        expected_response=RESP_ACK,
        expected_ack_cmd=CMD_ARM,
    )

    print("waiting for capture to complete", file=sys.stderr, flush=True)
    captured = wait_done(rah, args.app_id, args.timeout, args.rah_timeout, args.verbose)
    captured = min(captured, sample_count)
    print(
        f"captured {captured} samples, {channels} channels, "
        f"{actual_rate:.0f} samples/s",
        file=sys.stderr,
    )

    if args.legacy_read:
        samples = read_samples(rah, args.app_id, captured, args.rah_timeout, args.verbose)
    else:
        try:
            samples = read_samples_bulk(
                rah,
                args.app_id,
                captured,
                args.rah_timeout,
                args.max_read_bytes,
                args.verbose,
            )
        except RuntimeError as exc:
            if "rejected bulk read command" not in str(exc):
                raise
            print(
                "FPGA does not support bulk read; falling back to legacy per-sample readout",
                file=sys.stderr,
                flush=True,
            )
            samples = read_samples(rah, args.app_id, captured, args.rah_timeout, args.verbose)
    write_vcd(args.output, samples, channels, actual_rate)
    print(args.output)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except TimeoutError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
