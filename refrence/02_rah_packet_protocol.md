# 02 - RAH Packet Protocol

## Packet Width

This repo uses 48-bit RAH payload packets:

```verilog
parameter RAH_PACKET_WIDTH = 48;
```

The RAH infrastructure handles outer packet framing. Your app defines the meaning of the 48-bit payload.

## Current Logic Analyzer Command Format

The current OpenLogicBit app uses:

```text
[47:40] command
[39:32] argument / selector
[31: 0] value
```

Example command constants:

```text
0x01 CMD_INFO
0x10 CMD_SET_DIV
0x11 CMD_SET_COUNT
0x20 CMD_ARM
0x21 CMD_ABORT
0x22 CMD_RESET
0x30 CMD_STATUS
0x40 CMD_READ
0x41 CMD_READ_START
```

You can reuse this format or define a completely different one.

## Current Response Format

The current OpenLogicBit app uses:

```text
0x80 ACK     [39:32] echoed command, [31:0] value
0x81 INFO    [39:32] channel count,   [31:0] max depth
0x82 STATUS  [39:32] flags,           [31:0] selected status value
0x7f ERROR   [39:32] echoed command,  [7:0] error code
0xa0 SAMPLE  [39:8]  sample index,    [7:0] sample bits
0xa2 PACKED  [39:32] sample count,    [31:0] up to four sample bytes
0xa3 PAGE    [39:32] page flags,      [31:0] page sample count
```

## Recommended New-App Response Types

Use a small, predictable set first:

```text
0x80 ACK
0x7f ERROR
0x81 INFO
0x82 STATUS
0xa0 DATA
```

Add packed/page/compressed formats only after basic control and readout are working.

## Error Codes

Recommended common errors:

```text
0x01 BAD_CMD
0x02 BUSY
0x03 NO_DATA
0x04 BAD_ARG
0x05 OVERFLOW
0x06 UNSUPPORTED
```

## Protocol Rules

- Every control command should produce exactly one ACK or ERROR response.
- Bulk/stream commands may produce one ACK followed by many DATA packets.
- Include a count in the ACK before bulk readout.
- The host should never assume stream length without either a count or an explicit end marker.
- Echo the command in ACK/ERROR packets so stale responses can be detected.
- Make reset and abort legal at almost any time.

## Common Mistakes

- Sending data packets before ACKing the command that started the stream.
- Not echoing command ids in ACK/ERROR.
- Letting old responses remain in the receive queue after reset.
- Using command values on the host that do not match RTL constants.
- Returning a requested sample count instead of the actual clamped sample count.

## Assignment

Define your new app protocol.

Acceptance criteria:

- A host command map exists.
- Every command has a response rule.
- All multi-packet responses include a length or end condition.
- Error cases are documented.
- Host and RTL constants match.

