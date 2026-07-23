# 06 - Command Processor Design

## Purpose

The command processor is the control surface of your app. It converts RAH packets into app actions and responses.

## Responsibilities

- Pop command packets.
- Decode command fields.
- Validate arguments.
- Start, stop, reset, or configure app logic.
- Queue exactly one ACK/ERROR for control commands.
- Manage command-vs-stream priority.
- Expose status counters.

## Suggested Command Groups

Basic:

```text
CMD_INFO
CMD_RESET
CMD_STATUS
CMD_ABORT
```

Configuration:

```text
CMD_SET_MODE
CMD_SET_COUNT
CMD_SET_DIV
CMD_SET_TRIGGER
```

Runtime:

```text
CMD_ARM
CMD_STOP
CMD_PAUSE
CMD_RESUME
```

Readout:

```text
CMD_READ_ONE
CMD_READ_START
CMD_READ_PAGE
```

## Good Command FSM Shape

```text
IDLE
  if command FIFO not empty -> request pop
WAIT0
WAIT1
LATCH
EXECUTE
  if output response slot free -> execute and queue response
```

## Control Response Queue

Use a control response register:

```verilog
reg [RAH_PACKET_WIDTH-1:0] ctrl_frame_q;
reg ctrl_valid_q;
```

Only overwrite it when:

```text
ctrl_valid_q == 0
```

or when it drains in the same cycle.

## Stream Response Queue

Use a separate stream register:

```verilog
reg [RAH_PACKET_WIDTH-1:0] stream_frame_q;
reg stream_valid_q;
```

Priority should normally be:

1. Control responses.
2. Stream responses.

Reason:

- The host should be able to stop, query, or abort a stream.

## Status Counters

Useful counters:

```text
commands_seen
responses_sent
stream_packets_sent
output_stall_cycles
bad_commands
overflows
capture_count
read_remaining
max_stall
```

Expose them through:

```text
CMD_STATUS arg=N
```

## Common Mistakes

- Executing commands while response FIFO is full.
- Accepting commands faster than you can acknowledge them.
- Allowing bulk stream packets to starve control ACKs.
- Making `CMD_RESET` wait behind stream output.
- Not detecting stale host responses.

## Assignment

Build a command processor for a new app before building the real datapath.

Acceptance criteria:

- `CMD_INFO` returns version/capability info.
- `CMD_STATUS` returns at least command and response counts.
- `CMD_RESET` clears internal state.
- `CMD_ABORT` stops active streams.
- Unknown commands return `ERROR BAD_CMD`.
- Repeated commands do not hang RAH.

