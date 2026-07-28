#!/usr/bin/env python3
"""Capture Vaaman OpenLogicBit RAH samples and write VCD or sigrok .sr."""

from __future__ import annotations

import argparse
import ctypes
import ctypes.util
import contextlib
import signal
import sys
import time
import zipfile
from pathlib import Path


VERSION_APP_ID = 0
APP_ID = 1
PACKET_LEN = 6
MAX_RAH_TRANSFER_BYTES = 100_663_278
DEFAULT_RAH_READ_CHUNK_BYTES = 768
MAX_SAFE_BULK_PACKETS = 256
DEFAULT_BULK_PACKETS = MAX_SAFE_BULK_PACKETS
CLOCK_SELECT_MHZ = (25, 50, 100)
OUTPUT_FORMATS = ("auto", "vcd", "sr")

CMD_INFO = 0x01
CMD_SET_DIV = 0x10
CMD_SET_COUNT = 0x11
CMD_SET_TRIGGER = 0x12
CMD_SET_PRE = 0x13
CMD_SET_POST = 0x14
CMD_ARM = 0x20
CMD_ABORT = 0x21
CMD_RESET = 0x22
CMD_CONT_START = 0x23
CMD_STOP = 0x24
CMD_PAUSE = 0x25
CMD_RESUME = 0x26
CMD_STATUS = 0x30
CMD_READ = 0x40
CMD_READ_START = 0x41
CMD_READ_PAGE = 0x43

RESP_ACK = 0x80
RESP_INFO = 0x81
RESP_STATUS = 0x82
RESP_ERROR = 0x7F
RESP_SAMPLE = 0xA0
RESP_PACKED = 0xA2
RESP_PAGE = 0xA3

ERR_BUSY = 0x02
ERR_NO_DATA = 0x03

TRIGGER_MODES = {
    "immediate": 0,
    "rising": 1,
    "falling": 2,
    "high": 3,
    "low": 4,
    "value": 5,
}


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


def parse_u32(text: str) -> int:
    value = int(text, 0)
    if value < 0 or value > 0xFFFFFFFF:
        raise argparse.ArgumentTypeError("value must be between 0 and 0xffffffff")
    return value


def derive_timing(fpga_clock: float, sample_rate: float) -> tuple[int, float]:
    if sample_rate <= 0 or fpga_clock <= 0:
        raise ValueError("sample rates must be positive")
    if sample_rate > fpga_clock:
        raise ValueError(
            f"requested sample rate {sample_rate:.0f} exceeds FPGA clock {fpga_clock:.0f}"
        )

    divider = max(0, round(fpga_clock / sample_rate) - 1)
    actual_rate = fpga_clock / (divider + 1)
    return divider, actual_rate


def resolve_output_format(path: Path, requested: str) -> str:
    if requested != "auto":
        return requested
    if path.suffix.lower() == ".sr":
        return "sr"
    return "vcd"


def decode_sample_packet(response: bytes, expected_index: int) -> int:
    if len(response) != PACKET_LEN:
        raise RuntimeError(f"short sample packet: expected 6 bytes, got {len(response)}")
    if response[0] != RESP_SAMPLE:
        raise RuntimeError(
            f"unexpected packet at sample {expected_index}: {response.hex()}"
        )

    sample_index = int.from_bytes(response[1:5], "big")
    if sample_index != expected_index:
        raise RuntimeError(
            f"sample index mismatch: expected {expected_index}, got {sample_index} "
            f"packet={response.hex()}"
        )
    return response[5]


def decode_packed_packet(response: bytes) -> list[int]:
    if len(response) != PACKET_LEN:
        raise RuntimeError(f"short packed packet: expected 6 bytes, got {len(response)}")
    if response[0] != RESP_PACKED:
        raise RuntimeError(f"unexpected packed packet: {response.hex()}")

    count = response[1]
    if count < 1 or count > 4:
        raise RuntimeError(f"invalid packed sample count {count}: {response.hex()}")
    return list(response[2 : 2 + count])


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
        "FPGA-side RAH app wiring. If this happens immediately after programming, "
        "stop rah.service before bitman, wait 60 seconds after programming, restart "
        "rah.service, then retry with --verbose or --startup-delay 60. If RAH "
        "previously worked, disconnect "
        "unused external adapters or externally powered signal sources and retest; "
        "an FTDI adapter or leaking/shared external ground can also make app reads "
        "time out."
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
            if expected_response is not None and response[1] != command:
                if verbose:
                    print(
                        f"discarding stale error for cmd 0x{response[1]:02x} while "
                        f"waiting for cmd 0x{command:02x}",
                        file=sys.stderr,
                    )
                continue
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
    max_packets: int = 1024,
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


def read_status_value(
    rah: RahClient,
    app_id: int,
    selector: int,
    rah_timeout_s: float,
    verbose: bool,
) -> tuple[int, int]:
    status = transact(
        rah,
        app_id,
        CMD_STATUS,
        arg=selector,
        timeout_s=rah_timeout_s,
        verbose=verbose,
        expected_response=RESP_STATUS,
    )
    return status[1], be32(status)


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
        samples.append(decode_sample_packet(response, index))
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
    max_bulk_packets: int,
    verbose: bool,
) -> list[int]:
    raw_chunks: list[bytes] = []
    remaining_samples = count
    while remaining_samples:
        burst_samples = (
            remaining_samples
            if max_bulk_packets == 0
            else min(remaining_samples, max_bulk_packets)
        )
        command_value = 0 if max_bulk_packets == 0 else burst_samples
        start = transact(
            rah,
            app_id,
            CMD_READ_START,
            value=command_value,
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

        ack_samples = be32(start)
        if ack_samples == 0 or ack_samples > burst_samples or ack_samples > remaining_samples:
            raise RuntimeError(
                f"unexpected bulk read count {ack_samples}; expected at most {burst_samples}"
            )

        raw_chunks.append(
            read_exact(
                rah,
                app_id,
                ack_samples * PACKET_LEN,
                max_read_bytes,
                rah_timeout_s,
                verbose,
            )
        )
        remaining_samples -= ack_samples
        print(f"bulk read {count - remaining_samples}/{count} samples", file=sys.stderr)

    raw = b"".join(raw_chunks)

    samples: list[int] = []
    for offset in range(0, len(raw), PACKET_LEN):
        response = raw[offset : offset + PACKET_LEN]
        samples.append(decode_sample_packet(response, offset // PACKET_LEN))
    return samples


def build_trigger_config(args: argparse.Namespace, channels: int, sample_count: int) -> tuple[int, int, int, int, int]:
    mode = TRIGGER_MODES[args.trigger_mode]
    if (
        mode != TRIGGER_MODES["immediate"]
        or args.trigger_channel is not None
        or args.trigger_mask is not None
        or args.trigger_value is not None
        or args.pre_samples
        or args.post_samples is not None
    ):
        raise SystemExit("this FPGA build supports immediate capture only; trigger/pre/post capture is disabled")

    return mode, 0x01, 0x01, 0, max(sample_count - 1, 0)


def read_continuous_page(
    rah: RahClient,
    app_id: int,
    rah_timeout_s: float,
    max_read_bytes: int,
    verbose: bool,
) -> list[int] | None:
    header = transact(
        rah,
        app_id,
        CMD_READ_PAGE,
        timeout_s=rah_timeout_s,
        verbose=verbose,
        allow_error=True,
        expected_response=RESP_PAGE,
    )
    if header[0] == RESP_ERROR:
        if header[5] in (ERR_NO_DATA, ERR_BUSY):
            return None
        raise RuntimeError(
            f"FPGA rejected page read command 0x{header[1]:02x} with error 0x{header[5]:02x}"
        )
    if header[0] != RESP_PAGE:
        raise RuntimeError(f"unexpected page header: {header.hex()}")

    sample_count = be32(header)
    if sample_count == 0:
        return []

    packet_count = (sample_count + 3) // 4
    raw = read_exact(
        rah,
        app_id,
        packet_count * PACKET_LEN,
        max_read_bytes,
        rah_timeout_s,
        verbose,
    )

    samples: list[int] = []
    for offset in range(0, len(raw), PACKET_LEN):
        samples.extend(decode_packed_packet(raw[offset : offset + PACKET_LEN]))
    if len(samples) < sample_count:
        raise RuntimeError(
            f"packed page ended early: decoded {len(samples)}/{sample_count} samples"
        )
    if len(samples) > sample_count:
        samples = samples[:sample_count]
    return samples


def vcd_id(index: int) -> str:
    chars = []
    value = index
    while True:
        chars.append(chr(33 + (value % 94)))
        value //= 94
        if value == 0:
            return "".join(chars)


class VcdStreamWriter:
    def __init__(self, path: Path, channels: int, sample_rate: float) -> None:
        self._step_ns = max(1, round(1_000_000_000 / sample_rate))
        self._ids = [vcd_id(i) for i in range(channels)]
        self._channels = channels
        self._index = 0
        self._previous: int | None = None
        self._file = path.open("w", encoding="ascii")

        f = self._file
        f.write("$timescale 1 ns $end\n")
        f.write("$scope module logic $end\n")
        for channel in range(channels):
            f.write(f"$var wire 1 {self._ids[channel]} ch{channel} $end\n")
        f.write("$upscope $end\n")
        f.write("$enddefinitions $end\n")

    def write_samples(self, samples: list[int]) -> None:
        for sample in samples:
            self._file.write(f"#{self._index * self._step_ns}\n")
            changed = sample if self._previous is None else sample ^ self._previous
            for channel in range(self._channels):
                if self._previous is None or (changed & (1 << channel)):
                    bit = 1 if sample & (1 << channel) else 0
                    self._file.write(f"{bit}{self._ids[channel]}\n")
            self._previous = sample
            self._index += 1

    def flush(self) -> None:
        self._file.flush()

    def close(self) -> None:
        self._file.close()


def write_vcd(path: Path, samples: list[int], channels: int, sample_rate: float) -> None:
    writer = VcdStreamWriter(path, channels, sample_rate)
    try:
        writer.write_samples(samples)
    finally:
        writer.close()


def sigrok_unitsize(channels: int) -> int:
    return max(1, (channels + 7) // 8)


def sigrok_sample_bytes(sample: int, channels: int) -> bytes:
    unitsize = sigrok_unitsize(channels)
    encoded = 0
    for channel in range(channels):
        if sample & (1 << channel):
            encoded |= 1 << ((unitsize * 8) - 1 - channel)
    return encoded.to_bytes(unitsize, "big")


def sigrok_metadata(channels: int, sample_rate: float) -> str:
    lines = [
        "[global]",
        "sigrok version=0.5.2",
        "",
        "[device 1]",
        "driver=openlogicbit-rah",
        "capturefile=logic-1",
        f"unitsize={sigrok_unitsize(channels)}",
        f"total probes={channels}",
        "total analog=0",
        f"samplerate={round(sample_rate)}",
    ]
    lines.extend(f"probe{channel + 1}=ch{channel}" for channel in range(channels))
    return "\n".join(lines) + "\n"


class SigrokStreamWriter:
    def __init__(self, path: Path, channels: int, sample_rate: float) -> None:
        self._channels = channels
        self._zip = zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED)
        self._zip.writestr("version", "2\n")
        self._zip.writestr("metadata", sigrok_metadata(channels, sample_rate))
        self._logic = self._zip.open("logic-1", "w")

    def write_samples(self, samples: list[int]) -> None:
        data = bytearray()
        for sample in samples:
            data.extend(sigrok_sample_bytes(sample, self._channels))
        self._logic.write(data)

    def flush(self) -> None:
        flush = getattr(self._logic, "flush", None)
        if flush is not None:
            flush()

    def close(self) -> None:
        self._logic.close()
        self._zip.close()


def write_sigrok_session(path: Path, samples: list[int], channels: int, sample_rate: float) -> None:
    writer = SigrokStreamWriter(path, channels, sample_rate)
    try:
        writer.write_samples(samples)
    finally:
        writer.close()


def create_sample_writer(path: Path, channels: int, sample_rate: float, output_format: str):
    if output_format == "sr":
        return SigrokStreamWriter(path, channels, sample_rate)
    if output_format == "vcd":
        return VcdStreamWriter(path, channels, sample_rate)
    raise ValueError(f"unsupported output format {output_format!r}")


def run_continuous_capture(
    rah: RahClient,
    app_id: int,
    output: Path,
    channels: int,
    actual_rate: float,
    rah_timeout_s: float,
    max_read_bytes: int,
    page_limit: int,
    poll_interval_s: float,
    stop_on_drop: bool,
    flush_pages: int,
    output_format: str,
    verbose: bool,
) -> None:
    start = transact(
        rah,
        app_id,
        CMD_CONT_START,
        timeout_s=rah_timeout_s,
        verbose=verbose,
        expected_response=RESP_ACK,
        expected_ack_cmd=CMD_CONT_START,
    )
    page_depth = be32(start)
    print(
        f"continuous capture started, page_depth={page_depth} samples",
        file=sys.stderr,
        flush=True,
    )

    writer = create_sample_writer(output, channels, actual_rate, output_format)
    pages = 0
    samples_written = 0
    last_reported_dropped_pages = 0
    try:
        while page_limit == 0 or pages < page_limit:
            page = read_continuous_page(
                rah,
                app_id,
                rah_timeout_s,
                max_read_bytes,
                verbose,
            )
            if page is None:
                time.sleep(poll_interval_s)
                continue

            writer.write_samples(page)
            pages += 1
            samples_written += len(page)
            if flush_pages and pages % flush_pages == 0:
                writer.flush()
            print(
                f"continuous page {pages}: wrote {len(page)} samples "
                f"({samples_written} total)",
                file=sys.stderr,
                flush=True,
            )
            dropped = transact(
                rah,
                app_id,
                CMD_STATUS,
                arg=10,
                timeout_s=rah_timeout_s,
                verbose=verbose,
                expected_response=RESP_STATUS,
            )
            dropped_pages = be32(dropped)
            if dropped_pages != last_reported_dropped_pages:
                last_reported_dropped_pages = dropped_pages
                if stop_on_drop:
                    print(
                        f"WARNING: FPGA reported {dropped_pages} dropped page event(s); "
                        f"stopping and saving {output}",
                        file=sys.stderr,
                        flush=True,
                    )
                    break
                print(
                    f"WARNING: FPGA reported {dropped_pages} dropped page event(s); "
                    "continuing capture with a discontinuity",
                    file=sys.stderr,
                    flush=True,
                )
    except KeyboardInterrupt:
        print("stopping continuous capture", file=sys.stderr, flush=True)
    finally:
        with contextlib.suppress(Exception):
            transact(
                rah,
                app_id,
                CMD_STOP,
                timeout_s=rah_timeout_s,
                verbose=verbose,
                allow_error=True,
            )
        with contextlib.suppress(Exception):
            dropped = transact(
                rah,
                app_id,
                CMD_STATUS,
                arg=10,
                timeout_s=rah_timeout_s,
                verbose=verbose,
                expected_response=RESP_STATUS,
            )
            dropped_pages = be32(dropped)
            if dropped_pages:
                print(
                    f"WARNING: FPGA reported {dropped_pages} dropped page event(s)",
                    file=sys.stderr,
                    flush=True,
                )
        writer.flush()
        writer.close()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-a", "--app-id", type=int, default=APP_ID)
    parser.add_argument("-o", "--output", type=Path, default=Path("capture.vcd"))
    parser.add_argument(
        "--output-format",
        choices=OUTPUT_FORMATS,
        default="auto",
        help="capture file format; auto uses .sr for sigrok sessions and VCD otherwise",
    )
    parser.add_argument("-n", "--samples", type=int, default=0, help="0 means maximum FPGA depth")
    parser.add_argument("--fpga-clock", type=float, default=100_000_000.0)
    parser.add_argument(
        "--clock-select",
        type=int,
        choices=CLOCK_SELECT_MHZ,
        help="use a preset FPGA clock in MHz: 25, 50, or 100; overrides --fpga-clock",
    )
    parser.add_argument("--sample-rate", type=float, default=10_000_000.0)
    parser.add_argument("--timeout", type=float, default=10.0)
    parser.add_argument("--rah-timeout", type=float, default=3.0)
    parser.add_argument(
        "--read-mode",
        choices=("legacy", "bulk"),
        default="bulk",
        help=(
            "one-shot sample readout mode: bulk is fastest; "
            "legacy reads one sample per command"
        ),
    )
    parser.add_argument(
        "--legacy-read",
        action="store_const",
        const="legacy",
        dest="read_mode",
        help="same as --read-mode legacy",
    )
    parser.add_argument(
        "--bulk-read",
        action="store_const",
        const="bulk",
        dest="read_mode",
        help="same as --read-mode bulk",
    )
    parser.add_argument(
        "--max-read-bytes",
        type=int,
        default=DEFAULT_RAH_READ_CHUNK_BYTES,
        help="maximum bytes to request in one rah_read call",
    )
    parser.add_argument(
        "--bulk-packets",
        type=int,
        default=DEFAULT_BULK_PACKETS,
        help=(
            "maximum sample packets requested from the FPGA in one bulk burst; "
            f"0 means all remaining, but values above {MAX_SAFE_BULK_PACKETS} "
            "are rejected for this RAH encoder"
        ),
    )
    parser.add_argument(
        "--continuous",
        action="store_true",
        help="run ping-pong continuous capture and stream completed pages to the VCD",
    )
    parser.add_argument(
        "--continuous-pages",
        type=int,
        default=0,
        help="number of continuous pages to read; 0 runs until Ctrl+C",
    )
    parser.add_argument(
        "--continuous-poll-interval",
        type=float,
        default=0.001,
        help="seconds to wait before polling again when no completed page is ready",
    )
    parser.add_argument(
        "--stop-on-drop",
        action="store_true",
        help="stop continuous capture when the FPGA reports dropped pages",
    )
    parser.add_argument(
        "--continuous-flush-pages",
        type=int,
        default=1,
        help="flush the VCD after this many continuous pages; 0 flushes only on close",
    )
    parser.add_argument(
        "--trigger-mode",
        choices=("immediate",),
        default="immediate",
        help="one-shot trigger mode; this FPGA build supports immediate only",
    )
    parser.add_argument(
        "--trigger-channel",
        type=int,
        help="single channel index to trigger on; shorthand for a one-bit trigger mask",
    )
    parser.add_argument(
        "--trigger-mask",
        type=parse_u32,
        help="bit mask of channels used by the trigger, for example 0x01",
    )
    parser.add_argument(
        "--trigger-value",
        type=parse_u32,
        help="value used by --trigger-mode value, masked by --trigger-mask",
    )
    parser.add_argument(
        "--pre-samples",
        type=int,
        default=0,
        help="number of samples to keep before the trigger sample in one-shot mode",
    )
    parser.add_argument(
        "--post-samples",
        type=int,
        help=(
            "number of samples to capture after the trigger sample; default fills "
            "the requested one-shot sample count"
        ),
    )
    parser.add_argument(
        "--probe-rah",
        action="store_true",
        help="probe built-in RAH app_id 0 before running the logic capture",
    )
    parser.add_argument(
        "--startup-delay",
        type=float,
        default=0.0,
        help="seconds to wait after clearing stale responses before sending the first app command",
    )
    parser.add_argument(
        "--skip-reset",
        action="store_true",
        help="do not send the startup CMD_RESET; useful when diagnosing reset-response timeouts",
    )
    parser.add_argument(
        "--ignore-reset-timeout",
        action="store_true",
        help="continue to CMD_INFO if startup CMD_RESET times out",
    )
    parser.add_argument(
        "--debug-status",
        action="store_true",
        help="print extra FPGA status counters after capture completion",
    )
    parser.add_argument(
        "--drain-timeout",
        type=float,
        default=0.05,
        help="seconds to wait for stale app responses during startup drain",
    )
    parser.add_argument(
        "--drain-max-packets",
        type=int,
        default=1024,
        help="maximum stale app response packets to discard during startup drain",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print derived divider/timing and exit before opening RAH",
    )
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args()

    fpga_clock = (
        float(args.clock_select) * 1_000_000.0
        if args.clock_select is not None
        else args.fpga_clock
    )
    try:
        divider, actual_rate = derive_timing(fpga_clock, args.sample_rate)
    except ValueError as exc:
        raise SystemExit(str(exc)) from exc

    if args.max_read_bytes < PACKET_LEN:
        raise SystemExit("--max-read-bytes must be at least 6")
    if args.bulk_packets < 0:
        raise SystemExit("--bulk-packets must be non-negative")
    if args.bulk_packets > MAX_SAFE_BULK_PACKETS:
        raise SystemExit(
            f"--bulk-packets must be <= {MAX_SAFE_BULK_PACKETS}; larger bursts can "
            "stall on the current RAH encoder's final partial frame"
        )
    if args.continuous_pages < 0:
        raise SystemExit("--continuous-pages must be non-negative")
    if args.continuous_poll_interval < 0:
        raise SystemExit("--continuous-poll-interval must be non-negative")
    if args.continuous_flush_pages < 0:
        raise SystemExit("--continuous-flush-pages must be non-negative")
    if args.startup_delay < 0:
        raise SystemExit("--startup-delay must be non-negative")
    output_format = resolve_output_format(args.output, args.output_format)

    if args.dry_run:
        print(f"fpga_clock_hz={fpga_clock:.0f}")
        print(f"requested_sample_rate_hz={args.sample_rate:.0f}")
        print(f"divider={divider}")
        print(f"actual_sample_rate_hz={actual_rate:.6f}")
        return 0

    rah = RahClient()
    if args.probe_rah:
        probe_rah(rah, args.rah_timeout, args.verbose)

    print("clearing RAH receive buffer", file=sys.stderr, flush=True)
    rah.clear(args.app_id)
    drained = drain_stale_responses(
        rah,
        args.app_id,
        read_timeout_s=args.drain_timeout,
        max_packets=args.drain_max_packets,
        verbose=args.verbose,
    )
    if drained:
        print(f"drained {drained} stale app response(s)", file=sys.stderr, flush=True)

    if args.startup_delay:
        print(f"waiting {args.startup_delay:.3f}s before first app command", file=sys.stderr, flush=True)
        time.sleep(args.startup_delay)

    if args.skip_reset:
        print("skipping startup reset", file=sys.stderr, flush=True)
    else:
        print("resetting logic analyzer app", file=sys.stderr, flush=True)
        try:
            transact(
                rah,
                args.app_id,
                CMD_RESET,
                timeout_s=args.rah_timeout,
                verbose=args.verbose,
                expected_response=RESP_ACK,
                expected_ack_cmd=CMD_RESET,
            )
        except TimeoutError:
            if not args.ignore_reset_timeout:
                raise
            print(
                "startup reset timed out; continuing to CMD_INFO because "
                "--ignore-reset-timeout was set",
                file=sys.stderr,
                flush=True,
            )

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
    if args.samples and args.samples > max_depth:
        print(
            f"WARNING: requested {args.samples} samples but FPGA max depth is "
            f"{max_depth}; clamping capture to {sample_count} samples",
            file=sys.stderr,
            flush=True,
        )
    trigger_mode, trigger_mask, trigger_value, pre_samples, post_samples = build_trigger_config(
        args,
        channels,
        sample_count,
    )

    if args.continuous:
        print(
            f"configuring {channels} channels for continuous ping-pong capture",
            file=sys.stderr,
            flush=True,
        )
    else:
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

    if args.trigger_mode != "immediate":
        trigger_value_word = ((trigger_mask & 0xFF) << 8) | (trigger_value & 0xFF)
        transact(
            rah,
            args.app_id,
            CMD_SET_TRIGGER,
            trigger_value_word,
            arg=trigger_mode,
            timeout_s=args.rah_timeout,
            verbose=args.verbose,
            expected_response=RESP_ACK,
            expected_ack_cmd=CMD_SET_TRIGGER,
        )
        transact(
            rah,
            args.app_id,
            CMD_SET_PRE,
            pre_samples,
            timeout_s=args.rah_timeout,
            verbose=args.verbose,
            expected_response=RESP_ACK,
            expected_ack_cmd=CMD_SET_PRE,
        )
        transact(
            rah,
            args.app_id,
            CMD_SET_POST,
            post_samples,
            timeout_s=args.rah_timeout,
            verbose=args.verbose,
            expected_response=RESP_ACK,
            expected_ack_cmd=CMD_SET_POST,
        )
        print(
            "trigger configured: "
            f"mode={args.trigger_mode}, mask=0x{trigger_mask:02x}, "
            f"value=0x{trigger_value:02x}, pre={pre_samples}, post={post_samples}",
            file=sys.stderr,
            flush=True,
        )

    if args.continuous:
        run_continuous_capture(
            rah,
            args.app_id,
            args.output,
            channels,
            actual_rate,
            args.rah_timeout,
            args.max_read_bytes,
            args.continuous_pages,
            args.continuous_poll_interval,
            args.stop_on_drop,
            args.continuous_flush_pages,
            output_format,
            args.verbose,
        )
        print(args.output)
        return 0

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
    try:
        captured = wait_done(rah, args.app_id, args.timeout, args.rah_timeout, args.verbose)
    except TimeoutError as exc:
        with contextlib.suppress(Exception):
            transact(
                rah,
                args.app_id,
                CMD_ABORT,
                timeout_s=args.rah_timeout,
                verbose=args.verbose,
                allow_error=True,
            )
        if args.trigger_mode != "immediate":
            raise TimeoutError(
                f"triggered capture did not complete within {args.timeout:.1f}s; "
                f"no {args.trigger_mode} trigger was observed on mask "
                f"0x{trigger_mask:02x}"
            ) from exc
        raise
    captured = min(captured, sample_count)
    print(
        f"captured {captured} samples, {channels} channels, "
        f"{actual_rate:.0f} samples/s",
        file=sys.stderr,
    )
    if args.debug_status:
        flags, read_remaining = read_status_value(
            rah,
            args.app_id,
            1,
            args.rah_timeout,
            args.verbose,
        )
        _, commands_seen = read_status_value(
            rah,
            args.app_id,
            2,
            args.rah_timeout,
            args.verbose,
        )
        print(
            f"debug status: flags=0x{flags:02x} read_remaining={read_remaining} "
            f"commands_seen={commands_seen}",
            file=sys.stderr,
            flush=True,
        )

    if args.read_mode == "legacy":
        samples = read_samples(rah, args.app_id, captured, args.rah_timeout, args.verbose)
    else:
        try:
            samples = read_samples_bulk(
                rah,
                args.app_id,
                captured,
                args.rah_timeout,
                args.max_read_bytes,
                args.bulk_packets,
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
    if output_format == "sr":
        write_sigrok_session(args.output, samples, channels, actual_rate)
    else:
        write_vcd(args.output, samples, channels, actual_rate)
    print(args.output)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except TimeoutError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
