# OpenLogicBit RTL Capture Flowchart

This is a low-level view of the restored `openlogicbit_rah_app.v` logic. It follows the RTL execution order around each `posedge clk`: combinational wires are evaluated from old registered values, then nonblocking assignments update registers together at the end of the clock edge.

## 1. Combinational Wires Before The Clock Edge

```mermaid
flowchart TD
    OLD["Old registered state at start of cycle"]

    OLD --> CMD["cmd_w, arg_w, value_w from cmd_q"]
    OLD --> TARGETS["target/pre/post registers already clamped"]
    TARGETS --> TCNT["target_count_w = requested_target_q"]
    TARGETS --> PRET["pre_target_w = pre_target_q"]
    TARGETS --> POSTT["post_target_w = post_target_q"]

    OLD --> CAPTICK["capture_tick_w = capture_active_q and div_count_q == 0"]
    OLD --> WVALID["capture_write_valid_w = capture_tick_w and not blocked"]
    OLD --> WPAGE["capture_write_page_w = continuous_mode_q ? write_page_q : write_ptr_q[MSB]"]
    OLD --> WOFF["capture_write_offset_w = continuous_mode_q ? page_write_offset_q : write_ptr_q[LSBs]"]

    OLD --> PREAVAIL["trigger_pre_available_w = min(capture_count_q, pre_target_q)"]
    PREAVAIL --> START["trigger_read_start_w = write_ptr_q - trigger_pre_available_w"]
    PREAVAIL --> TAT["trigger_total_at_trigger_w = trigger_pre_available_w + 1"]

    OLD --> POSTNEXT["post_count_next_w = post_count_q + 1"]
    POSTNEXT --> TPOST["trigger_total_after_post_w = trigger_pre_count_q + 1 + post_count_next_w"]
    TAT --> CLAMP0["trigger_done_at_trigger_count_w = min(total_at_trigger, target_count_w)"]
    TPOST --> CLAMP1["trigger_done_after_post_count_w = min(total_after_post, target_count_w)"]

    OLD --> TRIGBASE["trigger_match base inputs"]
    TRIGBASE --> ARMED["capture_count_q >= pre_target_q"]
    TRIGBASE --> MASKNZ["trigger_mask_q != 0"]
    TRIGBASE --> PREV["sample_prev_valid_q"]
    TRIGBASE --> EDGEVAL["rising/falling/high/low/value comparison"]
    ARMED --> TMATCH["trigger_match_w"]
    MASKNZ --> TMATCH
    PREV --> TMATCH
    EDGEVAL --> TMATCH
```

## 2. Start Of Main Clocked Block

```mermaid
flowchart TD
    CLK["posedge clk"]
    RST{"rst?"}
    RESET["reset command state, target defaults, and reset_app_state()"]
    DEFAULTS["Default per-cycle assignments"]
    D0["send_data <= 0"]
    D1["request_data <= 0"]
    D2["ram_write_en_q <= 0"]
    STALL{"ctrl_valid_q or stream_valid_q while wr_fifo_full?"}
    STALLINC["output_stall_count_q++"]

    CLK --> RST
    RST -->|yes| RESET
    RST -->|no| DEFAULTS
    DEFAULTS --> D0 --> D1 --> D2 --> STALL
    STALL -->|yes| STALLINC
    STALL -->|no| OUTMUX
    STALLINC --> OUTMUX

    OUTMUX{"wr_fifo_full == 0?"}
    OUTMUX -->|no| PREFETCH
    OUTMUX -->|yes and ctrl_valid_q| SENDCTRL["resp_frame <= ctrl_frame_q; send_data <= 1; ctrl_valid_q <= 0"]
    OUTMUX -->|yes and no ctrl but stream_valid_q| SENDSTREAM["resp_frame <= stream_frame_q; send_data <= 1; stream_valid_q <= 0"]
    SENDCTRL --> PREFETCH
    SENDSTREAM --> PREFETCH

    PREFETCH["readout/packed prefetch valid flags advance"]
```

## 3. Registered RAM Write Stage

This is the timing-critical cleanup. The large capture control block no longer writes `sample_mem0/1` directly.

```mermaid
flowchart TD
    CAPWRITE{"capture_write_valid_w?"}
    NOWR["ram_write_en_q remains 0 this cycle"]
    STAGE0["ram_write_en_q <= 1"]
    STAGE1["ram_write_page_q <= capture_write_page_w"]
    STAGE2["ram_write_offset_q <= capture_write_offset_w"]
    STAGE3["ram_write_sample_q <= sample_i or sample_q"]

    CAPWRITE -->|no| NOWR
    CAPWRITE -->|yes| STAGE0 --> STAGE1 --> STAGE2 --> STAGE3

    MEMCLK["separate memory always block on this same clk"]
    OLDSTAGE["uses previous cycle ram_write_* registers"]
    BANK{"previous ram_write_page_q?"}
    MEM0["sample_mem0[previous offset] <= previous sample"]
    MEM1["sample_mem1[previous offset] <= previous sample"]

    MEMCLK --> OLDSTAGE --> BANK
    BANK -->|0| MEM0
    BANK -->|1| MEM1

    NOTE["Therefore capture arithmetic affects staging registers first; BRAM sees registered controls one cycle later"]
    STAGE3 --> NOTE
```

## 4. Capture Tick Divider

```mermaid
flowchart TD
    ACTIVE{"capture_active_q?"}
    DONE["skip capture engine"]
    DIVZERO{"div_count_q == 0?"}
    LOAD["div_count_q <= sample_div_q"]
    DEC["div_count_q <= div_count_q - 1"]
    TICK{"capture_tick_w?"}
    SAMPLEPATH["execute exactly one sample step"]

    ACTIVE -->|no| DONE
    ACTIVE -->|yes| DIVZERO
    DIVZERO -->|yes| LOAD
    DIVZERO -->|no| DEC
    LOAD --> TICK
    DEC --> TICK
    TICK -->|yes| SAMPLEPATH
    TICK -->|no| DONE
```

## 5. Immediate Trigger Mode

```mermaid
flowchart TD
    IMM["trigger_mode_q == TRIG_IMMEDIATE and capture_tick_w"]
    WPTR["write_ptr_q <= write_ptr_q + 1"]
    CCNT["capture_count_q <= capture_count_q + 1"]
    DONECHK{"capture_count_q + 1 >= target_count_w?"}
    LOOP["capture continues"]
    STOP["capture_active_q <= 0; capture_done_q <= 1"]
    R0["read_ptr_q <= 0"]
    R1["read_index_q <= 0"]
    R2["read_remaining_q <= capture_count_q + 1"]
    R3["memory_read_page_q <= 0"]
    R4["memory_read_offset_q <= 0"]

    IMM --> WPTR --> CCNT --> DONECHK
    DONECHK -->|no| LOOP
    DONECHK -->|yes| STOP --> R0 --> R1 --> R2 --> R3 --> R4
```

## 6. Triggered Mode: Pre-Trigger Phase

```mermaid
flowchart TD
    PRE["triggered mode and capture_tick_w"]
    S0["sample_prev_q <= sample_i/sample_q"]
    S1["sample_prev_valid_q <= 1"]
    W0["write_ptr_q <= write_ptr_q + 1"]
    SEEN{"trigger_seen_q?"}

    PRE --> S0 --> S1 --> W0 --> SEEN

    SEEN -->|yes| POSTPHASE["go to post-trigger phase"]
    SEEN -->|no| SAT{"capture_count_q != SAMPLE_DEPTH?"}
    SAT -->|yes| CINC["capture_count_q <= capture_count_q + 1"]
    SAT -->|no| CSAT["capture_count_q stays full-depth"]
    CINC --> MATCH
    CSAT --> MATCH

    MATCH{"trigger_match_w?"}
    MATCH -->|no| PRELOOP["remain in pre-trigger sampling"]
    MATCH -->|yes| HIT0["trigger_seen_q <= 1"]
    HIT0 --> HIT1["trigger_read_start_q <= trigger_read_start_w"]
    HIT1 --> HIT2["trigger_pre_count_q <= trigger_pre_available_w"]
    HIT2 --> HIT3["post_count_q <= 0"]
    HIT3 --> HIT4["capture_count_q <= trigger_total_at_trigger_w"]
    HIT4 --> STOPNOW{"post_target_w == 0 or trigger_total_at_trigger_w >= target_count_w?"}

    STOPNOW -->|no| POSTPHASE
    STOPNOW -->|yes| STOP0["capture_active_q <= 0; capture_done_q <= 1"]
    STOP0 --> RD0["read_ptr_q <= trigger_read_start_w"]
    RD0 --> RD1["read_index_q <= 0"]
    RD1 --> RD2["capture_count_q <= trigger_done_at_trigger_count_w"]
    RD2 --> RD3["read_remaining_q <= trigger_done_at_trigger_count_w"]
    RD3 --> RD4["memory_read_page_q <= trigger_read_start_w[MSB]"]
    RD4 --> RD5["memory_read_offset_q <= trigger_read_start_w[LSBs]"]
```

Low-level notes:

- `trigger_read_start_w` is computed from old `write_ptr_q` and old `capture_count_q`.
- `write_ptr_q <= write_ptr_q + 1` happens in the same clock edge, but the subtraction still uses the old value.
- The trigger sample is included by `trigger_total_at_trigger_w = trigger_pre_available_w + 1`.
- `trigger_armed_w` prevents trigger matching until `capture_count_q >= pre_target_q`.

## 7. Triggered Mode: Post-Trigger Phase

```mermaid
flowchart TD
    POST["trigger_seen_q == 1 and capture_tick_w"]
    P0["post_count_q <= post_count_next_w"]
    P1["capture_count_q <= trigger_total_after_post_w"]
    P2{"post_count_next_w >= post_target_w or trigger_total_after_post_w >= target_count_w?"}
    PLOOP["continue post-trigger sampling"]
    PSTOP["capture_active_q <= 0; capture_done_q <= 1"]
    PR0["read_ptr_q <= trigger_read_start_q"]
    PR1["read_index_q <= 0"]
    PR2["capture_count_q <= trigger_done_after_post_count_w"]
    PR3["read_remaining_q <= trigger_done_after_post_count_w"]
    PR4["memory_read_page_q <= trigger_read_start_q[MSB]"]
    PR5["memory_read_offset_q <= trigger_read_start_q[LSBs]"]

    POST --> P0 --> P1 --> P2
    P2 -->|no| PLOOP
    P2 -->|yes| PSTOP --> PR0 --> PR1 --> PR2 --> PR3 --> PR4 --> PR5
```

## 8. Continuous Ping-Pong Mode

```mermaid
flowchart TD
    CONT["continuous_mode_q and capture_tick_w"]
    WAIT{"page_wait_q?"}
    PAUSE{"capture_paused_q?"}
    DROP0["dropped_sample_count_q <= dropped_sample_count_q + 1"]
    DROP1["current_stall_samples_q <= current_stall_samples_q + 1"]
    DROP2["max_stall_samples_q updates if needed"]

    ACCEPT["accept sample into current page"]
    IDX["continuous_sample_index_q <= continuous_sample_index_q + 1"]
    CC["capture_count_q <= capture_count_q + 1"]
    PCNT{"write_page_q?"}
    P1["page1_sample_count_q++"]
    P0["page0_sample_count_q++"]
    FULL{"page_write_offset_q == all ones?"}
    OFFINC["page_write_offset_q <= page_write_offset_q + 1"]
    READY0["page_ready_q[current page] <= 1"]
    BUSY{"next_write_page_busy_w?"}
    OVER["overflow_q <= 1; dropped_page_count_q++; page_wait_q <= 1"]
    SWITCH["write_page_q <= next_write_page_w"]
    CLEAR["page_write_offset_q <= 0; clear next page sample count/start index"]

    CONT --> WAIT
    WAIT -->|yes| DROP0 --> DROP1 --> DROP2
    WAIT -->|no| PAUSE
    PAUSE -->|yes| END["no sample accepted"]
    PAUSE -->|no| ACCEPT --> IDX --> CC --> PCNT
    PCNT -->|1| P1 --> FULL
    PCNT -->|0| P0 --> FULL
    FULL -->|no| OFFINC
    FULL -->|yes| READY0 --> BUSY
    BUSY -->|yes| OVER
    BUSY -->|no| SWITCH --> CLEAR
```

## 9. Command-Side Target Register Updates

```mermaid
flowchart TD
    CMDSET{"CMD_EXEC accepted command"}
    SETCNT["CMD_SET_COUNT: requested_target_q <= clamp(value_w, 1..SAMPLE_DEPTH)"]
    SETPRE["CMD_SET_PRE: pre_target_q <= min(value_w, SAMPLE_DEPTH - 1)"]
    SETPOST["CMD_SET_POST: post_target_q <= min(value_w, SAMPLE_DEPTH - 1)"]
    ARM["CMD_ARM: reset_app_state(); capture_active_q <= 1"]
    ABORT["CMD_ABORT: capture_active_q <= 0; capture_done_q <= 0; readout disabled"]
    RESET["CMD_RESET: reset_trigger_config(); reset_app_state()"]

    CMDSET --> SETCNT
    CMDSET --> SETPRE
    CMDSET --> SETPOST
    CMDSET --> ARM
    CMDSET --> ABORT
    CMDSET --> RESET
```

## 10. Readout Pipeline

```mermaid
flowchart TD
    REQ{"CMD_READ or streaming readout wants sample?"}
    VALID{"capture_done_q and data remains?"}
    ERR["queue RESP_ERROR"]
    ADDR["memory_read_page_q/offset_q <= read_ptr_q page/offset"]
    MEMCLK["memory always block reads sample_mem page/offset"]
    SAMPLEQ["memory_read_sample_q updated after clk"]
    RESP["queue RESP_SAMPLE with memory_read_sample_q"]
    ADV["read_ptr_q++; read_index_q++; read_remaining_q--"]

    REQ --> VALID
    VALID -->|no| ERR
    VALID -->|yes| ADDR --> MEMCLK --> SAMPLEQ --> RESP --> ADV
```

