# One Capture Channel Workflow

This document follows one capture channel, called `chN`, from the FPGA input pin to the host-visible readout data. The diagrams are written at the signal-processing workflow level, not as copy-paste RTL.

`chN` means one bit inside the full captured sample bus:

```text
sample_i[N]
```

Even though this document follows one channel, the analyzer stores all enabled channels as one sample word. That matters because trigger decisions and RAM writes should use the same registered sample word for every channel.

## 1. One Channel Signal Path

```mermaid
flowchart TD
    PIN["External or internal signal on channel N"]
    PAD["FPGA input buffer / FPGAIO pin"]
    BUSBIT["sample_i[N]"]
    SAMPLEWORD["sample_i bus containing all channels"]
    TICK{"sample tick accepted?"}
    STAGE["registered RAM write stage"]
    RAMDATA["ram_write_sample_q[N]"]
    RAMCTRL["registered RAM enable, bank, and address"]
    RAM["sample_mem0 or sample_mem1"]
    READADDR["read pointer selects stored sample"]
    READQ["memory_read_sample_q[N]"]
    PACKET["RESP_SAMPLE or RESP_PACKED payload bit N"]
    HOST["CPU reconstructs channel N waveform"]

    PIN --> PAD --> BUSBIT --> SAMPLEWORD --> TICK
    TICK -->|no| HOLD["no new sample stored this cycle"]
    TICK -->|yes| STAGE
    STAGE --> RAMDATA
    STAGE --> RAMCTRL
    RAMDATA --> RAM
    RAMCTRL --> RAM
    RAM --> READADDR --> READQ --> PACKET --> HOST
```

Low-level meaning:

- `sample_i[N]` is not stored alone. It is one bit of the complete `sample_i` bus.
- On an accepted sample tick, the current bus value is staged into `ram_write_sample_q`.
- The staged write controls select:
  - which RAM bank receives the sample
  - which address/offset is written
  - whether a write happens at all
- The RAM write happens from registered controls, not from a long live expression.
- Later, readout selects the stored sample address and returns the same bit as `memory_read_sample_q[N]`.

## 2. Processing During Capture

Before any sample can move into RAM, the analyzer decides whether this clock cycle is an accepted sample cycle.

There are two related but different ideas:

```text
capture_tick_w
```

means "the sample divider says this is a sample time."

```text
capture_write_valid_w
```

means "this sample time is allowed to actually write a sample."

Current simplified logic:

```text
capture_tick_w =
    capture_active_q && (div_count_q == 0)

capture_write_valid_w =
    capture_tick_w &&
    (
        not continuous_mode_q
        or
        (
            not capture_paused_q
            and
            not page_wait_q
        )
    )
```

```mermaid
flowchart TD
    OLD["old registered analyzer state"]
    ACTIVE{"capture_active_q == 1?"}
    DIVZERO{"div_count_q == 0?"}
    TICK["capture_tick_w = 1"]
    NOTICK["capture_tick_w = 0"]
    CONT{"continuous_mode_q?"}
    PAUSED{"capture_paused_q?"}
    WAIT{"page_wait_q?"}
    ACCEPT["capture_write_valid_w = 1"]
    BLOCK["capture_write_valid_w = 0"]
    SAMPLE["current sample_i bus"]
    PREV["sample_prev_q"]
    TRIG["trigger engine compares current and previous sample"]
    WRITE_STAGE["stage sample_i, write bank, write offset, write enable"]
    COUNT["update capture counters / post counters / page counters"]
    DONE{"terminal condition reached?"}
    ACTIVE["remain active"]
    STOP["clear capture_active_q and set capture_done_q"]

    OLD --> ACTIVE
    ACTIVE -->|no| NOTICK
    ACTIVE -->|yes| DIVZERO
    DIVZERO -->|no| NOTICK
    DIVZERO -->|yes| TICK
    TICK --> CONT
    CONT -->|no| ACCEPT
    CONT -->|yes| PAUSED
    PAUSED -->|yes| BLOCK
    PAUSED -->|no| WAIT
    WAIT -->|yes| BLOCK
    WAIT -->|no| ACCEPT

    NOTICK --> NOOP["no sample is accepted"]
    BLOCK --> NOOP
    ACCEPT --> SAMPLE
    SAMPLE --> TRIG
    PREV --> TRIG
    SAMPLE --> WRITE_STAGE
    WRITE_STAGE --> COUNT
    TRIG --> COUNT
    COUNT --> DONE
    DONE -->|no| ACTIVE
    DONE -->|yes| STOP
```

For channel `chN`, these things happen together on an accepted sample:

1. `sample_i[N]` participates in trigger matching if `trigger_mask_q[N]` is set.
2. `sample_i[N]` is stored as bit `N` of the RAM sample word.
3. The previous value for edge detection becomes the old `sample_prev_q[N]`.
4. Capture counters advance once.
5. If the trigger or count condition completes the capture, readout metadata is prepared.

Important design rule:

```text
trigger input sample == stored RAM sample
```

If trigger logic sees one version of the signal and RAM stores another, the host will see captures that do not explain why the trigger fired.

## 3. Sample Tick Acceptance In Order

This is the simple ordered version of what happens each `clk` cycle.

### Step 1: Check Whether Capture Is Active

If `capture_active_q == 0`, the analyzer is not acquiring. No sample tick is accepted, even if the input signal changes.

```mermaid
flowchart TD
    CLK["posedge clk"]
    ACTIVE{"capture_active_q?"}
    IDLE["ignore sample_i for storage"]
    NEXT["continue to divider check"]

    CLK --> ACTIVE
    ACTIVE -->|0| IDLE
    ACTIVE -->|1| NEXT
```

### Step 2: Run The Sample Divider

The divider controls the sample rate. It allows the analyzer to sample slower than `system_clk`.

Current behavior:

- If `div_count_q == 0`, this cycle is a sample tick.
- On that tick, `div_count_q` reloads from `sample_div_q`.
- If `div_count_q != 0`, it decrements.

```mermaid
flowchart TD
    ACTIVE["capture_active_q == 1"]
    ZERO{"div_count_q == 0?"}
    RELOAD["div_count_q <= sample_div_q"]
    DEC["div_count_q <= div_count_q - 1"]
    TICK["capture_tick_w = 1"]
    NOTICK["capture_tick_w = 0"]

    ACTIVE --> ZERO
    ZERO -->|yes| RELOAD --> TICK
    ZERO -->|no| DEC --> NOTICK
```

Examples:

| `sample_div_q` | Accepted tick pattern |
|---:|---|
| `0` | every `system_clk` while active |
| `1` | every other clock |
| `9` | one accepted tick every 10 clocks |

So for a `100 MHz` `system_clk`:

- `sample_div_q = 0` gives `100 MS/s`.
- `sample_div_q = 1` gives `50 MS/s`.
- `sample_div_q = 9` gives `10 MS/s`.

### Step 3: Decide Whether The Tick Is Allowed To Write

Normal triggered/immediate capture:

- A divider tick is accepted directly.
- `capture_write_valid_w = capture_tick_w`.

Continuous ping-pong capture:

- A divider tick is accepted only if capture is not paused and the next page is not blocked.
- If `capture_paused_q == 1`, the tick is ignored.
- If `page_wait_q == 1`, the tick is ignored because the next page is still busy.

```mermaid
flowchart TD
    TICK{"capture_tick_w?"}
    MODE{"continuous_mode_q?"}
    PAUSE{"capture_paused_q?"}
    WAIT{"page_wait_q?"}
    ACCEPT["accept this sample"]
    DROPPAUSE["do not accept: paused"]
    DROPWAIT["do not accept: waiting for free page"]
    NOTICK["do not accept: not a sample tick"]

    TICK -->|no| NOTICK
    TICK -->|yes| MODE
    MODE -->|no| ACCEPT
    MODE -->|yes| PAUSE
    PAUSE -->|yes| DROPPAUSE
    PAUSE -->|no| WAIT
    WAIT -->|yes| DROPWAIT
    WAIT -->|no| ACCEPT
```

### Step 4: Stage The RAM Write

When the sample is accepted, the design stages the RAM write controls.

```text
ram_write_en_q     <= 1
ram_write_page_q   <= capture_write_page_w
ram_write_offset_q <= capture_write_offset_w
ram_write_sample_q <= sample_i
```

For channel `N`:

```text
ram_write_sample_q[N] <= sample_i[N]
```

This does not mean the CPU sees the sample immediately. It means the sample is now in the memory-write pipeline.

### Step 5: Update Capture Mode State

After a tick is accepted, different capture modes update different state.

Immediate mode:

- increment `write_ptr_q`
- increment `capture_count_q`
- stop when requested count is reached

Triggered mode before trigger:

- store current sample
- update `sample_prev_q`
- increment `write_ptr_q`
- grow `capture_count_q` until full
- check `trigger_match_w`
- if trigger hits, save read-start metadata and enter post-trigger phase or finish immediately

Triggered mode after trigger:

- store current sample
- increment post counter
- stop when post target or total target is reached

Continuous mode:

- store current sample into current page
- increment page offset and page sample count
- when page fills, mark page ready
- switch page if the other page is free
- enter `page_wait_q` and count drops/stalls if the other page is still busy

```mermaid
flowchart TD
    ACCEPT["accepted sample"]
    MODE{"capture mode"}
    IMM["immediate: count until requested target"]
    PRE["triggered pre: update history and look for trigger"]
    POST["triggered post: count post-trigger samples"]
    CONT["continuous: fill page and switch pages"]
    DONE{"mode says capture is complete?"}
    STOP["capture_done_q <= 1; capture_active_q <= 0"]
    KEEP["continue capture"]

    ACCEPT --> MODE
    MODE --> IMM --> DONE
    MODE --> PRE --> DONE
    MODE --> POST --> DONE
    MODE --> CONT --> DONE
    DONE -->|yes| STOP
    DONE -->|no| KEEP
```

### Step 6: What Does Not Count As Accepted

These cases do not create a stored sample:

- `capture_active_q == 0`
- `div_count_q != 0`
- continuous mode is paused
- continuous mode is waiting because the next page is busy
- reset or abort has cleared capture state

These cases may still see the physical input change, but the analyzer does not add a new sample to RAM.

### Step 7: Why This Matters For Debug

When a waveform has missing time or repeated values, ask:

- Did the divider intentionally skip cycles?
- Was continuous mode paused?
- Did `page_wait_q` block writes because the host was too slow?
- Did `capture_active_q` stop earlier than expected?
- Did trigger/post count mark done before the sample was written?
- Did RAM write staging add one internal cycle of latency but still preserve order?

The host should reason about accepted samples, not raw `system_clk` cycles. A VCD sample index is meaningful only for samples that were actually accepted and stored.

## 4. Legacy Trigger View For One Channel

The trigger engine, pre-trigger capture, and post-trigger capture were removed from the current modularized build. This section is retained only to explain what no longer exists.

In the current build:

- channel `N` is always stored when an immediate capture sample is accepted,
- channel `N` does not participate in trigger matching,
- `CMD_SET_TRIGGER`, `CMD_SET_PRE`, and `CMD_SET_POST` return `ERR_BAD_CMD`,
- one-shot capture stops only when `CMD_SET_COUNT` samples have been accepted.

Historical trigger flow:

```mermaid
flowchart TD
    CUR["current bit: sample_i[N]"]
    OLD["previous bit: sample_prev_q[N]"]
    MASK{"trigger_mask_q[N] == 1?"}
    MODE{"trigger mode"}
    RISE["rising: old=0 and current=1"]
    FALL["falling: old=1 and current=0"]
    HIGH["high: current=1"]
    LOW["low: current=0"]
    VALUE["value: current equals trigger_value_q[N]"]
    HITBIT["channel N contributes to trigger hit"]
    NOHIT["channel N ignored for trigger"]
    BUSREDUCE["combine masked channel results into trigger_match_w"]

    CUR --> MASK
    OLD --> MASK
    MASK -->|no| NOHIT
    MASK -->|yes| MODE
    MODE --> RISE --> HITBIT
    MODE --> FALL --> HITBIT
    MODE --> HIGH --> HITBIT
    MODE --> LOW --> HITBIT
    MODE --> VALUE --> HITBIT
    HITBIT --> BUSREDUCE
```

Historical trigger interpretation:

- `trigger_mask_q[N] = 0` means channel `N` cannot cause a trigger.
- Rising/falling modes need a valid previous sample.
- High/low/value modes only need the current sample.
- The complete trigger result is bus-level. One channel may be enough, or the mode may require a full masked bus match.

Corner cases:

- First accepted sample has no useful previous sample until `sample_prev_valid_q` is set.
- If the input bus is asynchronous, a binary counter may not be coherent even if every individual bit frequency looks right.
- Double-flopping one channel helps metastability for that bit, but it does not make a multi-bit bus coherent.

## 5. RAM Write View For One Channel

```mermaid
flowchart TD
    ACCEPT["accepted sample tick"]
    DATA0["ram_write_sample_q <= sample_i"]
    EN0["ram_write_en_q <= 1"]
    PAGE0["ram_write_page_q <= selected bank"]
    OFF0["ram_write_offset_q <= selected address"]
    NEXTCLK["next memory clock edge"]
    BANK{"ram_write_page_q"}
    MEM0["sample_mem0[offset][N] <= ram_write_sample_q[N]"]
    MEM1["sample_mem1[offset][N] <= ram_write_sample_q[N]"]

    ACCEPT --> DATA0
    ACCEPT --> EN0
    ACCEPT --> PAGE0
    ACCEPT --> OFF0
    DATA0 --> NEXTCLK
    EN0 --> NEXTCLK
    PAGE0 --> NEXTCLK
    OFF0 --> NEXTCLK
    NEXTCLK --> BANK
    BANK -->|0| MEM0
    BANK -->|1| MEM1
```

Why the staging exists:

- The sample engine may contain trigger logic, counters, pointer updates, and mode checks.
- The RAM should not see all that logic directly on its enable/address/data pins.
- Registering the RAM controls makes the critical path closer to:

```text
registered control -> RAM
```

instead of:

```text
counter arithmetic -> trigger/mode compare -> bank mux -> RAM enable
```

## 6. Readout View For One Channel

```mermaid
flowchart TD
    CPU["CPU asks for data"]
    READY{"capture_done and read_remaining > 0?"}
    ERR["return RESP_ERROR / ERR_NO_DATA"]
    ADDR["load memory_read_page_q and memory_read_offset_q"]
    RAMRD["RAM read returns stored sample word"]
    SAMPLEQ["memory_read_sample_q"]
    BITN["memory_read_sample_q[N]"]
    FRAME{"read mode"}
    SINGLE["RESP_SAMPLE: one sample per response"]
    PACKED["RESP_PACKED: up to four sample bytes per response"]
    HOST["host appends bit N to channel N waveform"]

    CPU --> READY
    READY -->|no| ERR
    READY -->|yes| ADDR --> RAMRD --> SAMPLEQ --> BITN --> FRAME
    FRAME --> SINGLE --> HOST
    FRAME --> PACKED --> HOST
```

Readout does not re-sample the pin. It only reads stored RAM contents. If the host sees a bad bit during readout, the bug is either:

- the original sample was wrong,
- the RAM write address/bank/data was wrong,
- the RAM read address/bank was wrong,
- or the host reconstructed samples in the wrong order.

## 7. CPU Command Frame Format

The CPU sends a RAH command frame that the analyzer decodes into:

```text
cmd_w   = cmd_q[47:40]
arg_w   = cmd_q[39:32]
value_w = cmd_q[31:0]
```

Command workflow:

```mermaid
flowchart TD
    CPU["CPU writes command frame"]
    QUEUE["RAH receive/data queue"]
    IDLE{"cmd_state_q == CMD_IDLE?"}
    REQ["request_data <= 1"]
    WAIT0["CMD_WAIT0"]
    WAIT1["CMD_WAIT1"]
    POP["CMD_POP: cmd_q <= data_frame"]
    EXEC["CMD_EXEC"]
    DECODE{"decode cmd_w"}
    UPDATE["update config/state registers"]
    RESP["queue ACK, INFO, STATUS, SAMPLE, PAGE, or ERROR"]
    DONE["cmd_state_q <= CMD_IDLE"]

    CPU --> QUEUE --> IDLE
    IDLE -->|queue not empty| REQ --> WAIT0 --> WAIT1 --> POP --> EXEC --> DECODE
    DECODE --> UPDATE --> RESP --> DONE
```

The command processor infers CPU intent from:

- `cmd_w`: what operation to perform.
- `arg_w`: mode selector or status selector.
- `value_w`: numeric payload such as sample count, divider, mask/value, or configuration word.

## 8. CPU Commands And Internal Meaning

| Command | Hex | CPU intent | How the analyzer interprets it | Main output |
|---|---:|---|---|---|
| `CMD_INFO` | `0x01` | Ask hardware capabilities | Return number of channels and max depth | `RESP_INFO` |
| `CMD_SET_DIV` | `0x10` | Configure sample divider | `sample_div_q <= value_w` | `RESP_ACK` |
| `CMD_SET_COUNT` | `0x11` | Configure total requested samples | Clamp `value_w` into `requested_target_q` | `RESP_ACK` |
| `CMD_SET_TRIGGER` | `0x12` | Legacy trigger configuration | Trigger capture is removed in this build | `RESP_ERROR / ERR_BAD_CMD` |
| `CMD_SET_PRE` | `0x13` | Legacy pre-trigger configuration | Pre-trigger capture is removed in this build | `RESP_ERROR / ERR_BAD_CMD` |
| `CMD_SET_POST` | `0x14` | Legacy post-trigger configuration | Post-trigger capture is removed in this build | `RESP_ERROR / ERR_BAD_CMD` |
| `CMD_ARM` | `0x20` | Start normal capture | If not busy, reset app state and set `capture_active_q` | `RESP_ACK` or `ERR_BUSY` |
| `CMD_ABORT` | `0x21` | Stop current activity immediately | Clear capture/readout/continuous state | `RESP_ACK` |
| `CMD_RESET` | `0x22` | Reset analyzer app/config | Reset trigger config and app state | `RESP_ACK` |
| `CMD_CONT_START` | `0x23` | Start continuous ping-pong capture | If not busy, reset app state and start continuous mode | `RESP_ACK` or `ERR_BUSY` |
| `CMD_STOP` | `0x24` | Stop continuous capture | Stop capture, mark partial page ready if needed | `RESP_ACK` |
| `CMD_PAUSE` | `0x25` | Pause continuous capture | Set `capture_paused_q` if in continuous mode | `RESP_ACK` or `ERR_NO_DATA` |
| `CMD_RESUME` | `0x26` | Resume continuous capture | Clear `capture_paused_q` if in continuous mode | `RESP_ACK` or `ERR_NO_DATA` |
| `CMD_STATUS` | `0x30` | Read status/debug counter | `arg_w` selects which status value to return | `RESP_STATUS` |
| `CMD_READ` | `0x40` | Read one sample response | If done and data remains, return `memory_read_sample_q` | `RESP_SAMPLE` or `ERR_NO_DATA` |
| `CMD_READ_START` | `0x41` | Start streaming readout | Enable readout pipeline for completed capture | `RESP_ACK` or `ERR_NO_DATA` |
| `CMD_READ_PAGE` | `0x43` | Read one continuous page | If a page is ready, start packed page readout | `RESP_PAGE` or error |

## 9. Command Effects On One Channel

For channel `N`, CPU commands affect the signal path like this:

```mermaid
flowchart TD
    CHBIT["sample_i[N]"]

    SETDIV["CMD_SET_DIV"]
    DIVIDER["sample_div_q"]
    TICK["sample tick rate"]

    SETCOUNT["CMD_SET_COUNT"]
    TARGETS["requested_target_q"]
    CAPCTL["capture stop count and readout length"]

    ARM["CMD_ARM"]
    ACTIVE["capture_active_q"]
    RAMWRITE["channel N samples can be written"]

    READ["CMD_READ / READ_START / READ_PAGE"]
    OUT["channel N bit appears in response payload"]

    SETDIV --> DIVIDER --> TICK
    SETCOUNT --> TARGETS --> CAPCTL
    ARM --> ACTIVE --> RAMWRITE
    READ --> OUT
```

Interpretation examples:

- If CPU sends `CMD_SET_TRIGGER`, `CMD_SET_PRE`, or `CMD_SET_POST`, this build returns `ERR_BAD_CMD`.
- If CPU sends `CMD_SET_DIV = 0`, the analyzer samples at the fastest configured tick rate.
- If CPU sends `CMD_SET_COUNT`, that count controls when one-shot immediate capture stops.
- If CPU sends `CMD_READ` before capture is done, the analyzer returns `ERR_NO_DATA`.

## 10. Response Types Returned To CPU

| Response | Hex | Meaning |
|---|---:|---|
| `RESP_ACK` | `0x80` | Command accepted; response includes echoed command and value |
| `RESP_INFO` | `0x81` | Hardware capability report |
| `RESP_STATUS` | `0x82` | Status flags plus selected status counter |
| `RESP_ERROR` | `0x7f` | Command rejected or cannot be completed |
| `RESP_SAMPLE` | `0xa0` | One sample, with sample index and sample bits |
| `RESP_PACKED` | `0xa2` | Packed sample bytes, used for faster readout |
| `RESP_PAGE` | `0xa3` | Continuous-page metadata before packed page data |

Common errors:

- `ERR_BAD_CMD`: unknown command or invalid trigger mode.
- `ERR_BUSY`: command cannot run because capture/readout is active.
- `ERR_NO_DATA`: requested data/page is not available.

## 11. Design Checks For One Channel

Use this checklist when debugging one channel:

- Does `sample_i[N]` reach the sampler with the expected polarity?
- Does the same sample word feed both RAM write data and trigger logic?
- Is `trigger_mask_q[N]` set when expecting channel `N` to trigger?
- Is `sample_prev_q[N]` valid before edge-trigger testing?
- Does `ram_write_sample_q[N]` match `sample_i[N]` on accepted ticks?
- Does the write address advance exactly once per accepted sample?
- Does readout reconstruct chronological order after wrap or page switch?
- Does the host decode bit `N` with the same channel mapping used by hardware?
- Are command changes applied before arming, not halfway through an active capture?
- If the signal is asynchronous, are observed glitches real transitions, metastability artifacts, or bus-coherency artifacts?
