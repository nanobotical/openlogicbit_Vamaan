# OpenLogicBit Debug Log

Purpose: keep a running engineering log of issues found during the FPGA logic analyzer bring-up, how they were debugged, what changed, and how each fix was verified.

Update rule: whenever an issue is fixed, append a new entry with:

- Date
- Symptom
- Root cause or current hypothesis
- Debug method
- Fix
- Verification
- Files changed
- Remaining risk

## 2026-07-22: Legacy Read Command Rejected

Status: investigated, not used as the main read path.

Symptom:

- Running `tools/rah_olb_capture.py` with `--read-mode legacy` failed after capture completed.
- FPGA responded to command `0x40` with error `0x03`.
- Debug status showed capture was complete and `read_remaining=65536`, but legacy read was still rejected.

Observed output:

```text
captured 65536 samples, 8 channels, 100000000 samples/s
debug status: flags=0x82 read_remaining=65536 commands_seen=10
RuntimeError: FPGA rejected command 0x40 with error 0x03
```

Debug method:

- Added/used `--debug-status`.
- Confirmed capture itself completed.
- Compared legacy command flow against bulk/immediate modes.

Conclusion:

- The capture engine could complete, but the legacy sample-read command path was not compatible with the current FPGA readout state/protocol.
- Bulk read remained the preferred path for later tests.

Remaining risk:

- Legacy read mode still needs a protocol-level review if it must be supported.

## 2026-07-22: Internal Counter Glitches In Bulk/Immediate Capture

Status: fixed for the validated internal counter test.

Symptom:

- Captured internal binary counter had correct per-channel median frequencies, but many pulse anomalies and sequence jumps.
- Examples included impossible bus transitions like `0x00 -> 0x2c`, `0x55 -> 0x75`, or delayed single-bit corrections.
- Reports showed:
  - `counter_glitches`
  - `sequence_jumps`
  - short pulses on individual channels
  - mismatched bus coherency

Debug method:

- Used `tools/verify_counter_vcd.py` with:

```text
--sample-rate 100000000
--connected-channels 0-7
--paste-report
--max-anomalies 12
--max-jumps 12
--window 6
```

- Compared:
  - immediate capture
  - immediate bulk capture
  - legacy mode
  - internal counter channel frequency checks
  - pulse width anomalies
  - cross-channel transition groups

Key observation:

- Per-channel frequencies were often correct, but bus sequence was not coherent.
- That pointed away from VCD timestamp generation and toward capture/storage timing, pin/output skew, or asynchronous bus capture.

Fix path:

- Reworked capture memory write timing so RAM controls are registered before reaching `sample_mem0` and `sample_mem1`.
- Staged:
  - RAM write enable
  - RAM bank select
  - RAM address
  - RAM data
- Kept trigger/capture arithmetic away from the final RAM write enable path.

Verification:

- Later internal counter report showed:

```text
channel_pulse_anomalies=0
counter_glitches=0
sequence_jumps=0
```

Remaining risk:

- External asynchronous buses can still appear incoherent if sampled without a proper source-synchronous clock or input alignment.

## 2026-07-22: Dual RAM / Ping-Pong Bank Switching Suspected

Status: partially addressed; continuous mode still has intentional loss behavior under slow readout.

Symptom:

- User asked whether swap issues could be caused by dual RAM ports or ping-pong switching.
- Some bad captures showed errors aligned with boundaries such as powers of two or page transitions.

Debug method:

- Compared bad sample windows around RAM/page boundaries.
- Checked whether captured counter jumped in a way consistent with stale bank data, delayed bank select, or unregistered memory control.

Conclusion:

- The major counter corruption was consistent with timing/control-path problems feeding RAM, not simply the existence of two RAM ports.
- However, continuous ping-pong mode can drop data if the next page is still busy when the active page fills.

Fix:

- Registered RAM bank select, address, enable, and sample data before RAM access.
- Added diagnostics for continuous dropped pages/sample slots in the test/drop capture path.

Verification:

- Snapshot/internal-counter capture became clean after registered memory-control fix.
- Continuous readout still reports dropped samples when host readout is slower than acquisition.

Remaining risk:

- Ping-pong continuous mode is lossy unless buffering or host bandwidth is sufficient.

## 2026-07-22: Oversized Internal Test RAM Caused Capture Instability

Status: fixed in test configuration.

Symptom:

- Internal counter capture glitched when the test analyzer depth was too large.
- Reducing the internal test analyzer depth helped stabilize the design.

Debug method:

- Compared behavior with larger default depth versus a smaller exact test depth.
- Correlated failures with timing pressure and RAM/control routing.

Fix:

- Set the internal test analyzer depth to exactly `65536` samples instead of the larger default `262144`.

Why it helped:

- Smaller RAM/buffer configuration reduced address/control width and placement/routing pressure.
- This did not fix the design principle by itself, but it reduced stress while debugging the real timing problem.

Remaining risk:

- If depth is increased again, timing must be rechecked after place-and-route.

## 2026-07-22: MIPI RX Calibration Clock Used As System Clock

Status: fixed architecturally.

Symptom:

- The design used `mipi_rx_cal_clk` as a general system clock.
- User wanted a separate system clock and did not want MIPI calibration clock driving analyzer logic or FIFOs.

Debug method:

- Reviewed clock usage in the top-level and `openlogicbit_rah_app.v`.
- Checked whether app logic and FIFOs were clocked from `mipi_rx_cal_clk`.

Fix:

- Separated `system_clk` from `mipi_rx_cal_clk`.
- Analyzer logic should use `system_clk`.
- MIPI calibration clock should remain only for MIPI calibration-related logic.

Remaining risk:

- Board constraints must correctly define the new system clock source.
- Any implicit/generated clocks must be constrained accurately.

## 2026-07-22: System Clock Constraint / PLL Source Issue

Status: user-side constraint issue identified.

Symptom:

- Efinity reported:

```text
Reference clock at GPIOR_166 connected to external clock pin 0 has not been defined
```

- User attempted to connect system clock to another PLL resource `pll_tr0` at `75 MHz`.
- User requirement remained `100 MHz`.

Debug method:

- Reviewed clock summary and constraints.
- Observed system clock target was constrained to 100 MHz, but max analyzed frequency was much lower.

Conclusion:

- Clock source and SDC/constraint setup must match the real board clocking.

## 2026-07-23: RAH App Timeout After Moving OpenLogicBit To 100 MHz

Status: RTL fix applied; needs new Efinity build and board test.

Symptom:

- New bitstream timed out on the first OpenLogicBit app command:

```text
ERROR: RAH read timed out for app_id=1
Command was 0x22
```

- The RAH version app at `app_id=0` still responded correctly after stopping the stale `rah.service`, which showed the basic RAH transport was alive.
- Older known-good bitstreams did not produce the repeated stale app responses or reset-command timeout.

Debug method:

- Probed RAH app 0 with `--probe-rah --verbose`.
- Confirmed app 0 returned the RAH version string.
- Compared the failing build against the older bitstream behavior.
- Reviewed the top-level clocking around `rah_decoder`, `rah_meta_app`, `rah_encoder`, and the OpenLogicBit app bridge.

Root cause hypothesis:

- The generated RAH-side FIFO/control path had been moved too far into the 100 MHz `system_clk` domain.
- That made the app command/response bridge sensitive to the 100 MHz timing/CDC implementation and could wedge before command `0x22` was acknowledged.
- The failure happened before capture started, so this was not a sample RAM or trigger issue.

Fix:

- Kept the core RAH command/response FIFOs on `rx_pixel_clk`.
- Kept the OpenLogicBit analyzer and sampler on `system_clk`.
- Removed the app-specific generated async command and response FIFOs from `top.v`.
- Added a one-command-at-a-time stable-payload toggle handshake from `rx_pixel_clk` to `system_clk`.
- Added a one-response-at-a-time stable-payload toggle handshake from `system_clk` back to `rx_pixel_clk`.
- Backpressure now comes from the response toggle being busy, so the app cannot overwrite an unaccepted response.

Verification:

- `effinity files/rtl/top.v` syntax passes with `iverilog`.
- `test/rtl/top.v` syntax passes with `iverilog`.
- Remaining warnings are from the unused/generated FIFO models' old generate style, not from the new bridge.

Files changed:

- `effinity files/rtl/top.v`
- `test/rtl/top.v`

Remaining risk:

- This still needs a full Efinity build and hardware test.
- If Efinity still reports setup violations, check that the RAH-side FIFOs are no longer clocked by `system_clk` and that the critical path is inside the analyzer, not inside the RAH packet path.
- If the board still times out on `0x22`, retest app 0 and app 1 separately with verbose logging to confirm whether the command request reaches OpenLogicBit or whether the RAH output FIFO is blocked.

## 2026-07-23: Bulk Read Hung After `CMD_READ_START`

Status: fixed in RTL; verified in simulation.

Symptom:

- The board no longer timed out on app reset.
- Commands and control responses worked through capture completion:

```text
RAH response app=1 data=802200000000
RAH response app=1 data=810800010000
RAH response app=1 data=801000000000
RAH response app=1 data=801100000010
RAH response app=1 data=802000000010
RAH response app=1 data=828200000010
RAH response app=1 data=804100000010
```

- The host then blocked at:

```text
RAH bulk read app=1 len=96
```

Debug method:

- Simulated `openlogicbit_rah_app` alone with a 16-sample capture and bulk read start.
- The app alone produced all 16 `RESP_SAMPLE` packets, so the app readout FSM and sample RAM were not the root cause.
- Simulated the app plus the top-level `system_clk` to `rx_pixel_clk` response toggle bridge.
- That simulation reproduced the failure pattern: only part of the sample stream crossed the bridge.

Root cause:

- `send_data` from `openlogicbit_rah_app` is a registered one-cycle pulse.
- The top-level bridge observes that pulse one `system_clk` cycle after the app decided to send it.
- During continuous bulk streaming, the app could issue the next packet before the bridge's `pending` flag was visible back to the app.
- The bridge accepted the first packet and silently ignored the next pulse because `pending` was already high.
- The host waited for 16 packets, but fewer packets reached RAH, so the bulk read blocked.

Fix:

- Changed app backpressure from only:

```verilog
openlogicbit_resp_pending_sys
```

to:

```verilog
openlogicbit_resp_pending_sys | openlogicbit_send_data
```

- This makes the app see the bridge as busy during the exact cycle when its registered send pulse is being captured.
- The app now waits for the response CDC handshake to complete before issuing the next sample packet.

Verification:

- Added `test/tb_openlogicbit_bulk_read.v`.
  - Verifies the app produces 16 sample packets after `CMD_READ_START`.
- Added `test/tb_openlogicbit_response_bridge.v`.
  - Reproduced the partial-stream failure before the fix.
  - Passes after the fix with `rx_sent=20` and `rx_samples=16`.
- `effinity files/rtl/top.v` syntax passes with `iverilog`.
- `test/rtl/top.v` syntax passes with `iverilog`.

Files changed:

- `effinity files/rtl/top.v`
- `test/rtl/top.v`
- `test/tb_openlogicbit_bulk_read.v`
- `test/tb_openlogicbit_response_bridge.v`
- `test/openlogicbit_debug_log.md`

Remaining risk:

- Hardware still needs to be rebuilt and retested.
- Throughput is intentionally conservative because the bridge carries one response packet at a time.
- If larger bulk reads are too slow, replace the one-packet bridge with a small CDC FIFO that is explicitly known to meet timing in this device and clock plan.

## 2026-07-23: 100 MHz Sampling-Rate Regression Test Added

Status: tool added; hardware run should be done on the board.

Symptom:

- After the RAH response bridge fix, a 65536-sample immediate capture verified cleanly:

```text
timestamp_step_ns=10
expected_step_ns=10
channel_pulse_anomalies=0
counter_glitches=0
sequence_jumps=0
```

- We need a repeatable command that checks the effective sample rate, not just whether a VCD file was created.

Debug method:

- Used the internal binary counter as the sampling-rate reference.
- The VCD timestamp step checks the host-side timebase.
- The measured bit frequencies check the effective hardware sample cadence and detect decimation or skipped samples.

Fix:

- Added `tools/test_sampling_rate.py`.
- The tool can:
  - run a fresh hardware capture;
  - verify the resulting VCD;
  - assert timestamp step tolerance;
  - assert measured counter-frequency tolerance;
  - assert zero pulse anomalies, counter glitches, and sequence jumps.

Verification:

- Python syntax check passed:

```text
python3 -m py_compile tools/test_sampling_rate.py tools/verify_counter_vcd.py tools/rah_olb_capture.py
```

- Local skip-capture execution could not verify the board VCD because `/tmp/olb_immediate_100m.vcd` exists on the board, not on this development machine.

Files changed:

- `tools/test_sampling_rate.py`
- `README.md`
- `test/openlogicbit_debug_log.md`

Remaining risk:

- The final pass/fail result must be collected on the board because it depends on live RAH capture hardware.

## 2026-07-23: Snapshot Depth Probe Showed 65536 Max Samples

Status: tool fixed.

Symptom:

- A previous `--samples 131072` sampling-rate test appeared to pass.
- The FPGA depth probe later returned:

```text
RAH response app=1 data=810800010000
```

Decode:

- `0x81` = info response
- `0x08` = 8 channels
- `0x00010000` = 65536 max snapshot samples

Root cause:

- `rah_olb_capture.py` correctly clamps requested snapshot samples to the FPGA-reported `max_depth`.
- `tools/test_sampling_rate.py` printed the requested `--samples` value instead of asserting the VCD's actual parsed sample count.
- That made an oversized-depth test look like it validated 131072 samples even if the capture was clamped to 65536.

Fix:

- `tools/test_sampling_rate.py` now parses the verifier's `samples=` field and fails if it differs from the requested `--samples`.
- `tools/rah_olb_capture.py` now prints an explicit warning when `--samples` is larger than the FPGA max depth.

Verification:

- Python syntax check passed for both updated tools.

Remaining risk:

- None for reporting. Actual snapshot depth is still set by the Efinity RTL parameter wired in `top.v`.
- Using a 75 MHz PLL source does not satisfy a fixed 100 MHz system clock requirement.

Remaining risk:

- The design cannot meet or be correctly analyzed at 100 MHz unless the actual `system_clk` source is valid and constrained.

## 2026-07-22: Critical Timing Path From Pre/Post Target Logic To RAM Enable

Status: improved, then further redesign attempt reverted.

Symptom:

- Efinity timing showed worst setup slack near `-10 ns`.
- Critical path:

```text
u_openlogicbit/pre_samples_q or pre_target_q
-> wide subtraction/comparison logic
-> capture/target control logic
-> RAM bank selection
-> sample_mem0/sample_mem1 RE
```

- Path had around 13 to 14 logic levels and about 19 ns data delay.

Debug method:

- Inspected top timing paths.
- Identified that RAM itself was not the main issue.
- The generated RAM enable/read-enable path was too deep.

Root cause:

- Arithmetic, comparison, capture-state conditions, bank selection, and memory enable were all feeding RAM controls in one cycle.

Fix:

- Pre-clamped target values into registered width-limited registers:
  - `requested_target_q`
  - `pre_target_q`
  - `post_target_q`
- Replaced live 32-bit sample-count command values in timing-critical comparisons.
- Registered RAM write controls:
  - `ram_write_en_q`
  - `ram_write_page_q`
  - `ram_write_offset_q`
  - `ram_write_sample_q`
- Moved memory access into a dedicated clocked memory block.
- Kept final RAM write enable driven by a shallow registered path.

Verification:

- RTL compiled with `iverilog`.
- Slack improved from around `-10 ns` to around `-5 ns`.

Remaining risk:

- Still not fully timing-clean at 100 MHz.
- Further timing work should focus on remaining RAM read-enable/readout paths and any high-fanout target/control nets.

## 2026-07-22: Circular Pre/Post Capture Redesign Worsened Timing

Status: reverted.

Symptom:

- A proposed circular-buffer implementation for pre/post-trigger capture was added.
- After place-and-route, slack worsened to around `-12 ns`.

Debug method:

- Compared timing before and after circular-buffer rewrite.
- Looked for new pointer arithmetic, state/control complexity, and additional RAM control logic.

Conclusion:

- The circular-buffer architecture may be valid, but that implementation put too much new logic on timing-sensitive paths.
- Functional architecture and timing architecture must be designed together.

Fix:

- Reverted the circular-buffer rewrite.
- Preserved the earlier useful timing fixes:
  - registered RAM controls
  - clamped target registers
  - separated memory always block

Remaining risk:

- A future circular-buffer design should be built with explicit two-stage control:
  - Stage 1 computes next metadata/control.
  - Stage 2 performs RAM access using registered enable/address/data.

## 2026-07-22: Continuous Ping-Pong Capture Drops Samples Under Slow Readout

Status: behavior understood and instrumented.

Symptom:

- Continuous capture reported:

```text
dropped_pages=2
dropped_sample_slots=34626152
max_stall=31037098 samples
```

- At 100 MS/s, this corresponds to hundreds of milliseconds of missed sample slots.

Debug method:

- Added/used `tools/rah_olb_capturedrop.py`.
- Reduced `--max-read-bytes` to stress slow readout.
- Ran continuous capture with one page and no poll delay.
- Read final continuous stall counters.

Conclusion:

- In continuous ping-pong mode, if the next page is still busy when the current page fills, the design intentionally drops/stalls samples.
- Smaller block RAM/page depth makes page turnover more frequent, so host readout must keep up more often.

Fix:

- Added diagnostic reporting:
  - dropped pages
  - dropped sample slots
  - max stall
  - current stall

Remaining risk:

- This is not a no-loss continuous architecture.
- To avoid loss, design needs enough buffering/cache or external memory bandwidth to cover worst-case host stalls.

## 2026-07-22: Cache RAM Sizing For Host Readout Stall

Status: design calculation discussed, not implemented.

Symptom:

- User asked how large cache RAM must be to cover `50 us` of slow readout at `100 MS/s`.

Calculation:

```text
100,000,000 samples/s * 50 us = 5000 samples
```

- For 8 channels at 1 bit/channel:

```text
5000 samples * 8 bits = 40000 bits = 5000 bytes
```

Conclusion:

- Minimum ideal cache for 50 us is 5000 sample slots.
- Practical cache should include margin for packet overhead, arbitration latency, page-boundary effects, and worst-case host stalls.

Remaining risk:

- Real measured stalls were hundreds of milliseconds, far larger than 50 us, so a 50 us cache would not solve the observed slow-readout test.

## 2026-07-22: Double-Flopping Capture Inputs

Status: clarified as not a complete bus-coherency fix.

Symptom:

- User asked whether double-flopping capture inputs would fix timing/glitch issues.

Conclusion:

- Double-flopping helps metastability for individual asynchronous bits.
- It does not guarantee coherent capture of a multi-bit binary counter or asynchronous bus.
- It also adds latency and can make different bits settle on different cycles if the source is not synchronous.

Design guidance:

- For internal synchronous test counter, use the same clocking/pipeline discipline so the full bus is sampled coherently.
- For external asynchronous buses, use a source-synchronous clock, handshake, Gray code, or protocol-aware sampling if bus coherency matters.

Remaining risk:

- External signals can still show apparent glitches if they transition near the analyzer sample clock.

## 2026-07-22: Mermaid Flowchart Parse Error

Status: fixed.

Symptom:

- Mermaid failed to parse a flowchart line containing:

```text
start = write_ptr - min(capture_count, pre_
```

- Parser complained at `min(...)` and parentheses.

Debug method:

- Identified that unquoted node labels containing operators, parentheses, and punctuation can break Mermaid parsing.

Fix:

- Rewrote `test/openlogicbit_capture_flowchart.md` with quoted labels.
- Added a lower-level RTL flow description in separate Mermaid sections.

Verification:

- Re-read the generated file and checked that sections are present and labels are quoted.

Remaining risk:

- Some Mermaid renderers differ. Keep complex expressions inside quoted node labels.

## 2026-07-22: Modularized Immediate-Only Analyzer

Status: implemented and syntax-checked.

Symptom / design request:

- User wanted the logic analyzer modularized.
- User also wanted trigger, pre-trigger, and post-trigger capture logic removed.

Debug/design method:

- Inspected the existing monolithic `openlogicbit_rah_app.v`.
- Identified the removable trigger/pre/post structures:
  - trigger mode constants beyond immediate
  - trigger mask/value registers
  - previous-sample edge trigger state
  - pre/post target registers
  - trigger read-start arithmetic
  - post-trigger counters
  - triggered capture branch in the live capture FSM
- Kept immediate counted capture and continuous ping-pong capture.
- Kept continuous stall counters because they are still useful for readout-bandwidth debugging.

Fix:

- Added a separate RAM module:
  - `effinity files/rtl/openlogicbit_sample_ram.v`
  - `test/rtl/openlogicbit_sample_ram.v`
- Moved dual-bank sample RAM and registered write staging into that module.
- Simplified one-shot capture to count-only immediate capture.
- Removed trigger/pre/post datapath from production and test RTL copies.
- Changed `CMD_SET_TRIGGER`, `CMD_SET_PRE`, and `CMD_SET_POST` to return `ERR_BAD_CMD`.
- Updated Python tools to reject non-immediate trigger/pre/post options before sending unsupported commands.
- Added the new RAM source file to:
  - `effinity files/rah.xml`
  - `test/rah_internal_counter.xml`

Verification:

- Python syntax check passed with:

```text
PYTHONPYCACHEPREFIX=/tmp/openlogicbit_pycache python3 -m py_compile tools/rah_olb_capture.py tools/rah_olb_capturedrop.py tools/verify_counter_vcd.py
```

- App-level RTL syntax checks passed for production and test copies:

```text
iverilog -g2012 openlogicbit_sample_ram.v openlogicbit_rah_app.v
```

- Top-level RTL syntax checks passed for production and test projects when including FIFO IP wrappers.
- Remaining warnings were existing generated FIFO width/generate warnings, not new module errors.

Files changed:

- `effinity files/rtl/openlogicbit_rah_app.v`
- `effinity files/rtl/openlogicbit_sample_ram.v`
- `effinity files/rah.xml`
- `test/rtl/openlogicbit_rah_app.v`
- `test/rtl/openlogicbit_sample_ram.v`
- `test/rah_internal_counter.xml`
- `tools/rah_olb_capture.py`
- `tools/rah_olb_capturedrop.py`
- `test/openlogicbit_debug_log.md`

Remaining risk:

- Need to rerun Efinity place-and-route timing at 100 MHz.
- Continuous capture remains intentionally lossy if host/page readout is too slow.
- Host commands for trigger/pre/post are now intentionally unsupported for this build.

## 2026-07-22: Propagated Test RTL Improvements To Main Efinity Project

Status: implemented and syntax-checked.

Symptom / design request:

- User asked to take all improvements implemented under `test/rtl` and apply them to the main `effinity files` project.
- The main app RTL was already aligned, but the main top-level and constraints still lacked the test-side clocking/depth improvements.

Fix:

- Updated `effinity files/rtl/top.v` to match the corrected `test/rtl/top.v`.
- Added separate `system_clk` top-level input for OpenLogicBit logic.
- Moved OpenLogicBit command FIFO read side, response FIFO write side, app clock, and internal counter to `system_clk`.
- Kept `mipi_rx_cal_clk` only for MIPI calibration-related use.
- Set OpenLogicBit depth in top-level to:

```text
OLB_TEST_SAMPLE_DEPTH = 65536
OLB_TEST_SAMPLE_DEPTH_W = 16
```

- This makes continuous ping-pong page depth:

```text
65536 / 2 = 32768 samples per page
```

- Added OpenLogicBit response backpressure using response FIFO full/almost-full/prog-full and RAH encoder full/almost-full/prog-full.
- Removed stale external `logic_i[7:0]` analyzer GPIO entries from `effinity files/rah.peri.xml` to match the internal-counter top-level.
- Updated `effinity files/rtl/constraints.sdc` with:

```text
create_clock -period 10.0000 system_clk
```

- Added `system_clk` to the exclusive clock groups.
- Fixed a typo in `test/rtl/top.v`: `OLB_CMD_WAIT` became `OLB_CMD_WAIT1`.

Verification:

- Confirmed `effinity files/rtl` and `test/rtl` are identical:

```text
diff -qr "effinity files/rtl" test/rtl
```

- Main top-level RTL syntax check passed with FIFO IP wrappers included.
- Remaining warnings are existing generated FIFO wrapper warnings.

Files changed:

- `effinity files/rtl/top.v`
- `effinity files/rtl/constraints.sdc`
- `effinity files/rah.peri.xml`
- `test/rtl/top.v`
- `test/openlogicbit_debug_log.md`

Remaining risk:

- The main project still needs a real Efinity build/place-and-route to prove 100 MHz timing.
- The `system_clk` top-level port must be connected to a valid 100 MHz board/PLL clock in the Efinity peripheral/clock setup.

## 2026-07-22: 100 MHz VCD Timestamp Fixed, Remaining Single-Sample Corruption

Status: RTL mitigation implemented; needs Efinity timing/build and hardware retest.

Symptom:

- The VCD timestamp step now matches the requested 100 MHz sample rate:

```text
timestamp_step_ns=10
expected_step_ns=10
```

- Lower counter bits mostly measured at the expected frequencies.
- The capture still showed thousands of one-sample sequence jumps.
- The bad values recovered on the next sample and appeared around address/counter boundaries such as sample 64, 128, 192, and 511/512.
- Because the test source is the internal counter, this is not external pin skew.

Debug conclusion:

- Host packet ordering was not the cause because `rah_olb_capture.py` checks every sample packet index and did not report index mismatches.
- The pattern looked like missed or corrupted RAM sample writes/readout bytes rather than an asynchronous external bus issue.
- A likely timing-sensitive path remained in the capture tick generation:

```text
div_count_q == 0 -> capture_tick_w -> capture_write_valid_w -> ram_write_req_q
```

- At 100 MHz sampling the divider is zero, so this wide live comparison is unnecessary on the hot write/count path.

Fix:

- Added a registered sample tick:

```text
sample_tick_q
sample_every_clock_q
```

- `CMD_SET_DIV` now records whether the design is sampling every clock:

```text
sample_every_clock_q <= (value_w == 32'd0)
```

- RAM write request generation now uses a shallow registered path:

```text
capture_active_q && sample_tick_q
```

- For the 100 MHz case, the live `div_count_q == 0` comparison no longer feeds the RAM write request path.

Behavioral impact:

- Adds one internal `system_clk` of latency after arming before the first accepted sample.
- Does not change the requested sample count.
- Does not change the VCD sample spacing.

Verification:

- App RTL syntax check passed.
- Main top-level RTL syntax check passed with FIFO IP wrappers included.
- Remaining compile warnings are existing generated FIFO wrapper warnings.

Files changed:

- `effinity files/rtl/openlogicbit_rah_app.v`
- `test/rtl/openlogicbit_rah_app.v`
- `test/openlogicbit_debug_log.md`

Next verification:

- Rebuild and program the Efinity bitstream.
- Confirm the post-route `system_clk` setup slack is non-negative.
- Rerun the immediate 100 MHz internal-counter capture and verifier.

## 2026-07-22: Registered Sample Byte Before RAM Write Stage

Status: implemented and syntax-checked; needs hardware retest.

Symptom:

- Retesting after registering the sample tick still showed about the same number of one-sample corruptions.
- The report continued to show valid 100 MHz VCD timestamps and correct low-bit frequencies, but ch6/ch7 frequencies were wrong.
- Example shape:

```text
expected boundary value -> one incorrect byte -> correct boundary value one sample later
```

- Because packet indexes were still accepted by the Python decoder, command/packet ordering was still not the likely cause.

Debug conclusion:

- The remaining likely hot path was the sampled byte entering the RAM write staging path.
- Even with an internal counter source, the 8 counter bits still route through the analyzer sample input and can arrive at the RAM write datapath with skew if timing is poor.

Fix:

- Added `sample_stage_q` in `openlogicbit_rah_app.v`.
- The app now registers `sample_i` every `system_clk`.
- RAM write staging now uses the registered byte:

```text
ram_write_sample_q <= sample_stage_q
```

instead of directly using:

```text
ram_write_sample_q <= sample_i
```

Behavioral impact:

- Adds one internal `system_clk` of sample-data latency.
- Does not change the number of accepted samples.
- Does not change host-visible packet indexes or VCD sample spacing.

Verification:

- App RTL syntax check passed.
- Main top-level RTL syntax check passed with FIFO IP wrappers included.
- `effinity files/rtl` and `test/rtl` still match.

Files changed:

- `effinity files/rtl/openlogicbit_rah_app.v`
- `test/rtl/openlogicbit_rah_app.v`
- `test/openlogicbit_debug_log.md`

Next verification:

- Rebuild and program a fresh Efinity bitstream.
- Re-run immediate 100 MHz capture.
- If corruption remains, add a diagnostic readout mode that bypasses sample RAM and returns a synthetic counter from read index. That will isolate RAM/capture corruption from response FIFO/RAH transport corruption.

## 2026-07-22: RAH Timeout After Moving App To `system_clk`

Status: peripheral clock wiring fix implemented; needs Efinity regenerate/build/program.

Symptom:

- Host command timed out immediately during app reset:

```text
Command was 0x22
```

- `CMD_RESET` is the first OpenLogicBit command after clearing the host receive buffer.
- A timeout here means the RAH transport accepted the outgoing packet, but the OpenLogicBit app never returned an ACK.

Debug conclusion:

- `top.v` had been changed so OpenLogicBit command FIFO read side, app logic, response FIFO write side, and internal counter run from `system_clk`.
- `effinity files/rah.peri.xml` still did not define or generate a clock named `system_clk`.
- Therefore the generated design could leave the app clock undriven or incorrectly connected.
- If `system_clk` is not running, the command FIFO read side never advances and `CMD_RESET` cannot be processed.

Fix:

- Added a separate 100 MHz PLL output named `system_clk` to the peripheral XML.
- Kept `mipi_rx_cal_clk` as its own MIPI calibration clock.
- Both clocks use the same PLL output divider value, but the RTL now receives a distinct named system clock.

Files changed:

- `effinity files/rah.peri.xml`
- `test/rah_internal_counter.peri.xml`
- `test/openlogicbit_debug_log.md`

Next verification:

- Regenerate/rebuild the Efinity project so the new peripheral clock reaches `top.system_clk`.
- Program the fresh bitstream.
- Retry `rah_olb_capture.py`.
- If `CMD_RESET` still times out, first check that the Efinity-generated top wrapper exposes/connects `system_clk`, then check the PLL/ref-clock warning messages.

Follow-up observation:

- A later retry produced:

```text
FPGA rejected command 0x00 with error 0x01
```

- This also occurred at the startup reset transaction.
- `0x01` is `ERR_BAD_CMD`, and `0x00` is not a valid OpenLogicBit command.
- This can happen if a stale error response arrives after a previous timeout, or if the command FIFO/app clock path is still miswired and the app is seeing a zero command word.
- Diagnostic command should be run with `--verbose`, a longer `--drain-timeout`, and `--probe-rah` to separate transport/service issues from app-id-1 clock/wiring issues.

## 2026-07-23: RAH Service File Descriptor Exhaustion

Status: diagnosed as host/service issue; requires service restart before FPGA app debugging can continue.

Symptom:

- `rah_olb_capture.py` hung while clearing the receive buffer.
- Diagnostic run with `--probe-rah` hung on app id 0:

```text
probing RAH version app at app_id=0
RAH write app=0 cmd=0x00 value=0
RAH read app=0 len=6
```

- `systemctl status rah.service` showed repeated daemon errors:

```text
fopen: Too many open files
```

Debug conclusion:

- App id 0 is the built-in RAH version app. If app id 0 cannot answer, this is not specific to the OpenLogicBit app RTL.
- The daemon has likely leaked or exhausted file descriptors after long uptime or repeated interrupted sessions.
- Any app id 1 timeout or bad command response after this point is not trustworthy until the RAH daemon is restarted and app id 0 responds cleanly.

Recovery steps:

```text
sudo systemctl restart rah.service
sudo systemctl status rah.service --no-pager -l
```

- Then rerun the diagnostic `--probe-rah --verbose` command before running a full capture.
- If programming a fresh bitstream, stop `rah.service` before programming, wait after programming, then restart the service.

## 2026-07-23: App 1 Returns Non-OpenLogicBit/Stale Responses After RAH Recovery

Status: host diagnostic improved; FPGA app wiring/bitstream still must be verified if reset ACK does not appear.

Symptom:

- After restarting/recovering `rah.service`, the built-in RAH version app at app id 0 responded correctly:

```text
RAH response app=0 data=312e332e3130
```

- This decodes to ASCII `1.3.10`, so the RAH daemon and basic transport are working again.
- The OpenLogicBit app at app id 1 still did not return the expected reset ACK.
- While waiting for `CMD_RESET` ACK, the app id 1 stream repeatedly returned:

```text
630000000001
000000000001
```

- It eventually returned:

```text
7f0000000001
```

Debug conclusion:

- A valid OpenLogicBit reset response from the current RTL must be:

```text
802200000000
```

- Response types `0x63` and `0x00` are not produced by the current OpenLogicBit response protocol.
- `7f0000000001` is an OpenLogicBit `RESP_ERROR` for command `0x00` with `ERR_BAD_CMD`.
- Since the host had just sent command `0x22`, an error for command `0x00` is stale or indicates that the app command bridge/app clock path is delivering zero command words.
- This points away from the RAH daemon and toward stale FPGA-side queues, stale host-side app1 packets, an old bitstream, or app1 command/response bridge clocking.

Host-side fix:

- Increased startup stale-response drain limit from 64 packets to 1024 packets.
- Added `--drain-max-packets` so this can be tuned from the command line.
- Changed `transact()` so a stale `RESP_ERROR` for a different command is discarded while waiting for a specific command response, instead of aborting the run immediately.

Files changed:

- `tools/rah_olb_capture.py`
- `test/openlogicbit_debug_log.md`

Next verification:

- Rerun the diagnostic with `--verbose`, `--probe-rah`, and a nonzero `--drain-timeout`.
- If the log reaches `RAH response app=1 data=802200000000`, app1 reset is working and capture can continue.
- If it only drains stale frames and then times out, verify that the freshly programmed bitstream includes the current `top.v`, `openlogicbit_rah_app.v`, `openlogicbit_sample_ram.v`, and the generated `system_clk` connection.

Follow-up RTL hardening:

- The added app1 command/response bridge used async FIFOs with `.a_rst_i(1'b0)`.
- The OpenLogicBit app instance also had `.rst(1'b0)`.
- This made app1 sensitive to FPGA-side stale/unknown FIFO state after programming, service failure, or partial startup.
- Added short power-on reset shift registers in the `rx_pixel_clk` and `system_clk` domains.
- The reset now:
  - clears the app1 command bridge FSM;
  - clears the app1 response bridge FSM;
  - resets the app1 command and response async FIFOs;
  - resets the OpenLogicBit app state;
  - resets the internal counter test source.

Files changed:

- `effinity files/rtl/top.v`
- `test/rtl/top.v`
- `test/openlogicbit_debug_log.md`

Verification:

- `tools/rah_olb_capture.py` compiles with `py_compile`.
- `top.v` in both RTL trees parses past syntax checking; Icarus then stops only at expected missing generated/vendor modules such as `async_fifo`, `video_gen`, `rah_meta_app`, `rrq`, and `synchronous_fifo`.

Second follow-up after current-build failure:

- Current generated bitstream returned a repeated app id 1 payload:

```text
5d0000000001
```

- This is also not an OpenLogicBit response type.
- Since an older known-good bitstream does not produce this stream, the issue is in the current RTL build, not the Python command format.
- The RAH encoder still had internal app output FIFOs and its frame FSM reset tied off or relying only on declaration initializers:

```text
.a_rst_i(1'b0)
```

- Therefore app id 1 could appear non-empty after startup and the encoder could transmit garbage/stale payloads before the OpenLogicBit app generated a real response.

Fix:

- Added explicit `rst` input to `rah_encoder`.
- Reset the encoder FSM, read enables, data counters, frame data, busy flag, and app selection.
- Connected the encoder's internal async and synchronous FIFOs to reset.
- Added explicit `rst` input to `rah_decoder`.
- Reset the decoder FSM, command FIFO write enables, sequence tracking, and decoder app FIFOs.
- Added separate startup reset shift registers in `top.v` for:
  - `rx_pixel_clk` domain: decoder and app1 command bridge;
  - `tx_pixel_clk` domain: encoder and app response output queues;
  - `system_clk` domain: OpenLogicBit app and internal counter.

Files changed:

- `effinity files/rtl/top.v`
- `effinity files/rtl/rah_encoder.v`
- `effinity files/rtl/rah_decoder.v`
- `test/rtl/top.v`
- `test/rtl/rah_encoder.v`
- `test/rtl/rah_decoder.v`
- `test/openlogicbit_debug_log.md`

Verification:

- Full local Verilog elaboration with generated FIFO IP files succeeds for both `effinity files/rtl` and `test/rtl`.
- Remaining warnings are existing generated FIFO datacount width warnings.
- `tools/rah_olb_capture.py` still compiles with `py_compile`.

## 2026-07-23 - Adapted OpenLogicBit Top To New RAH Reference Integration

Symptom:

- The current build did not respond to app1 reset command `0x22`.
- Verbose host logs repeatedly drained non-protocol app1 frames such as:

```text
5d0000000001
```

- The older known-good bitstream did not show this behavior.
- The new copied RAH reference in `rah/` uses the RAH decoder and encoder FIFOs as the clock-domain bridge into the app/system clock domain.

Root cause found:

- Our top-level integration had added a second OpenLogicBit-specific command FIFO from `rx_pixel_clk` to `system_clk`.
- It also had a second response FIFO from `system_clk` back to `rx_pixel_clk`.
- This was not how the new RAH reference is structured.
- The extra bridge created more FIFO state and app-valid state that could power up or reset differently from the RAH core, which matched the repeated stale app1 frame symptom.

Fix:

- Removed the extra OpenLogicBit command and response bridge FIFOs from `top.v`.
- Changed `rah_decoder.rd_clk` from `rx_pixel_clk` to `system_clk`.
- Changed `rah_meta_app.clk` from `rx_pixel_clk` to `system_clk`.
- Changed `rah_encoder.wr_clk` from `rx_pixel_clk` to `system_clk`.
- Wired `openlogicbit_rah_app` directly to:
  - `data_queue_empty[OPENLOGICBIT]`;
  - `data_queue_almost_empty[OPENLOGICBIT]`;
  - `GET_DATA_RAH(OPENLOGICBIT)`;
  - `request_data[OPENLOGICBIT]`;
  - `SET_DATA_RAH(OPENLOGICBIT)`;
  - `write_apps_data[OPENLOGICBIT]`.
- Kept the explicit reset hardening on `rah_decoder`, `rah_encoder`, and the OpenLogicBit app.
- Adapted `rah_encoder` app FIFO count lookup to the new reference style:

```verilog
assign data_count = wr_count[id * FIFO_ADD_WIDTH +: FIFO_ADD_WIDTH];
```

- Set the encoder FIFO count width to 8 bits to match the generated 256-deep `synchronous_fifo` wrapper.

Files changed:

- `effinity files/rtl/top.v`
- `effinity files/rtl/rah_encoder.v`
- `test/rtl/top.v`
- `test/rtl/rah_encoder.v`
- `test/openlogicbit_debug_log.md`

Verification:

- Full local Verilog elaboration succeeds for the main RTL tree.
- Full local Verilog elaboration succeeds for the test RTL tree.
- Remaining warnings are from generated Efinix FIFO wrappers reporting 8-bit wrapper count ports against 9-bit internal IP count ports.
- Python host tool still compiles with `py_compile`.

Expected board test result:

- After rebuilding and programming this source, app1 reset should return:

```text
RAH response app=1 data=802200000000
```

- Repeated stale payloads like `5d0000000001`, `630000000001`, or `000000000001` while waiting for reset ACK should disappear.

## 2026-07-23 - Copied New RAH Reference Support Files Into Efinity Tree

New hypothesis:

- The repeated stale/non-protocol app1 frames may be related to running one side of the generated RAH FIFOs from the 100 MHz `system_clk`.
- This means the previous direct RAH integration should be treated as suspicious until board testing proves it is stable.
- The safer long-term direction may be to keep the RAH video/packet FIFOs in the RAH clock domains and cross only low-rate command/control state into the 100 MHz sampler domain with explicit handshakes.

Action taken:

- Copied the relevant new RAH reference support files from `rah/` into `effinity files/` so the Efinity-side tree is self-contained for future integration work.
- Added:
  - `effinity files/rtl/data_path_interface.v`
  - `effinity files/rtl/uart.v`
  - `effinity files/rtl/debug/mipi_uart_bridge.v`
  - all `effinity files/rtl/mem_ctrl/*.v`
  - `effinity files/ip/sync_fifo/`
  - `effinity files/ip/sync_128_fifo/`

Important project-list decision:

- The copied DDR/data-path files were not added to the active `rah.xml` compile list.
- Reason: the current OpenLogicBit top does not instantiate them, and adding unused DDR reference modules to the active project causes elaboration problems in local checks because several reference files declare parameters/signals after first use.
- Keeping them physically present but inactive avoids breaking the current build while preserving the reference files for later DDR/cache work.

Minor cleanup in copied inactive files:

- Reordered `NUM_FIFO` before `NUM_PORTS` in `rtl/mem_ctrl/dram_interface.v`.
- Moved `PORT_ID_WIDTH` localparam before expressions that use it in `rtl/mem_ctrl/dram_controller.v`.

Verification:

- `effinity files/rah.xml` is well-formed XML.
- The active OpenLogicBit RTL set still elaborates locally with generated FIFO IP.
- Remaining warnings are generated FIFO wrapper count-width warnings.

## 2026-07-23 - Fixed Efinity Elaboration Failure In RAH Encoder

Symptom:

- Efinity synthesis failed during elaboration with:

```text
ERROR: rtl/rah_encoder.v(131): net 'mipi_rst' is constantly driven from multiple places
ERROR: rtl/rah_encoder.v(368): found another driver here
```

- Related warnings also appeared:
  - generated FIFO wrapper exposed 8-bit occupancy count but internal FIFO IP expected 9 bits;
  - `rrq` counter expressions were wider than the destination register;
  - encoder `cnt` assignments truncated 32-bit expressions into the FIFO count width.

Root cause:

- The reset hardening added `mipi_rst <= 1'b1` in the frame-counter always block.
- The original encoder FSM already drove `mipi_rst`.
- That created two procedural drivers for the same register, which Efinity rejects.

Fix:

- Removed the `mipi_rst` assignment from the frame-counter block.
- Kept `mipi_rst` reset in the main encoder FSM reset branch, so the register has one driver.
- Restored `rah_encoder.FIFO_ADD_WIDTH` to 9, which is correct for a 256-entry FIFO occupancy count.
- Changed generated FIFO wrapper count ports to 9 bits:
  - `async_fifo.wr_datacount_o`
  - `async_fifo.rd_datacount_o`
  - `synchronous_fifo.datacount_o`
- Made `rrq` use a minimum-width counter and sized increment expression.
- Sliced `data_len` before assigning it into encoder `cnt`, and used a sized decrement.

Files changed:

- `effinity files/rtl/rah_encoder.v`
- `effinity files/rtl/rrq.v`
- `effinity files/ip/async_fifo/async_fifo.v`
- `effinity files/ip/synchronous_fifo/synchronous_fifo.v`
- test RTL copies of `rah_encoder.v` and `rrq.v`

Verification:

- Main RTL elaborates locally.
- Test RTL elaborates locally.
- Remaining local warnings are only generated FIFO `begin/end` style warnings.

## 2026-07-23 - Broke App Control Logic Out Of Sample RAM Read Enable Timing Path

Symptom:

- Efinity final STA reported the worst `system_clk` setup path ending at `u_openlogicbit/u_sample_ram/sample_mem0...|RE`.
- The reported startpoints included:
  - `u_openlogicbit/cmd_q[45]`
  - `u_openlogicbit/packed_remaining_q[4]`
  - `u_openlogicbit/packed_remaining_q[1]`
- The target was 100 MHz / 10.000 ns, while the report showed about 73.975 MHz maximum analyzed frequency and -3.518 ns worst setup slack.
- Hold timing still passed.

RTL trace:

- `cmd_q` is the stored 48-bit RAH command frame in `openlogicbit_rah_app.v`.
- `cmd_q[45]` is part of `cmd_w = cmd_q[47:40]`; the RTL uses `cmd_w` in command decode and in `cmd_blocks_stream_w`.
- `packed_remaining_q` is the packed page readout sample countdown.
- `packed_remaining_q` feeds `packed_can_fetch_w`.
- `packed_can_fetch_w` gates the packed read prefetch branch, which updates `memory_read_page_q` and `memory_read_offset_q`.
- `openlogicbit_sample_ram.v` previously had no explicit read enable. It always conditionally read one of the two RAM banks:

```verilog
if (read_page_i)
    read_sample_o <= sample_mem1[read_offset_i];
else
    read_sample_o <= sample_mem0[read_offset_i];
```

- Because the RAM read bank choice was conditional and ungated, Efinity inferred RAM read-enable logic from the upstream app conditions that determine when `memory_read_page_q` and `memory_read_offset_q` are used.
- That let command decode and packed-readout countdown logic become part of the inferred RAM RE path.

Fix:

- Added an explicit registered app-side read request, `ram_read_req_q`.
- Added a `read_req_i` input to `openlogicbit_sample_ram`.
- The sample RAM now only reads when `read_req_i` is asserted:

```verilog
if (read_req_i) begin
    if (read_page_i)
        read_sample_o <= sample_mem1[read_offset_i];
    else
        read_sample_o <= sample_mem0[read_offset_i];
end
```

- Asserted `ram_read_req_q` only when the app intentionally issues or primes a RAM read:
  - capture completion primes sample 0;
  - `CMD_READ` advances to the next sample;
  - bulk readout prefetch loads `read_ptr_q`;
  - packed page readout prefetch loads `packed_read_offset_q`;
  - packed readout completion restores the normal read pointer.

Expected timing impact:

- The RAM RE endpoint should now be driven by the single registered `ram_read_req_q` path instead of command decode or packed countdown conditions.
- The reported long route into the RAM RE endpoint should move from `cmd_q` / `packed_remaining_q` driven logic to a shallow register-to-RAM-enable path.
- This does not intentionally add protocol-visible latency; the existing readout logic already has prefetch/sample-valid staging.
- `CMD_READ` still relies on the primed read at capture completion for its first returned sample.

Files changed:

- `effinity files/rtl/openlogicbit_rah_app.v`
- `effinity files/rtl/openlogicbit_sample_ram.v`
- `test/rtl/openlogicbit_rah_app.v`
- `test/rtl/openlogicbit_sample_ram.v`

Local verification:

- App-only bulk read test passes:

```text
PASS sent=20 samples=16
```

- Top-level response bridge bulk read test passes:

```text
PASS rx_sent=20 rx_samples=16
```

- Main Efinity RTL set elaborates locally with `iverilog`.
- The local machine does not have Efinity tools on PATH, so full `efx_map` / place-and-route / STA must be rerun on the Efinity machine.

Required Efinity validation:

- Rebuild from `effinity files/rah.xml`.
- Confirm the previous worst endpoint `u_openlogicbit/u_sample_ram/sample_mem0...|RE` is no longer driven through `cmd_q[45]` or `packed_remaining_q`.
- Compare new WNS and maximum analyzed `system_clk` frequency against the previous -3.518 ns / 73.975 MHz report.
- If the bottleneck moves, inspect the new top failing path before making more RTL changes.

## 2026-07-23 - Removed Capture-Complete Comparator From Sample RAM Read Enable Path

New STA symptom:

- After adding explicit `read_req_i`, Efinity still reported Sample RAM RE endpoints as the worst `system_clk` setup endpoints.
- The new failing startpoints moved to `capture_count_q[6]`, `capture_count_q[8]`, and `capture_count_q[10]`.
- Reported timing was about -4.104 ns WNS and 70.902 MHz maximum analyzed `system_clk`.

RTL trace:

- The only direct RTL path from `capture_count_q` into a Sample RAM read request was the capture-completion branch:

```verilog
if (capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1} >= target_count_w) begin
    ...
    memory_read_page_q   <= 1'b0;
    memory_read_offset_q <= {PAGE_DEPTH_W{1'b0}};
    ram_read_req_q       <= 1'b1;
end
```

- This made the RAM read request depend on the capture-completion comparator.
- That matched the STA startpoints: bits of `capture_count_q` were used by the wide add/compare that decided whether to prime the first read.

Fix:

- Removed the capture-completion writes to `memory_read_page_q`, `memory_read_offset_q`, and `ram_read_req_q`.
- Legacy `CMD_READ` no longer depends on capture-completion pre-read.
- Added two command FSM states:
  - `CMD_READ_WAIT0`
  - `CMD_READ_WAIT1`
- `CMD_READ` now issues its own RAM read for `read_ptr_q`, waits for the synchronous RAM output, then queues the `RESP_SAMPLE` packet.
- Bulk readout behavior is unchanged; it already had explicit prefetch/sample-valid staging.

Expected timing impact:

- The capture-completion add/compare still drives capture stop/status registers, but it no longer drives Sample RAM RE.
- The `capture_count_q -> sample_mem*.RE` endpoint path should disappear.
- Remaining Sample RAM RE paths, if any, should start from readout control registers such as `ram_read_req_q`, `readout_*`, or packed readout registers rather than `capture_count_q`.

Verification:

- App-only bulk read test:

```text
PASS sent=20 samples=16
```

- Legacy per-sample read test:

```text
PASS legacy_samples=2
```

- Top-level response bridge test:

```text
PASS rx_sent=20 rx_samples=16
```

- Active Efinity RTL set still elaborates locally with `iverilog`.

Required Efinity validation:

- Rebuild and rerun final STA.
- Check specifically whether paths from `capture_count_q[*]` still end at `u_sample_ram/sample_mem*.RE`.
- If the bottleneck moves, inspect the new startpoint/endpoint before changing unrelated logic.

## 2026-07-23 - Added RAM-Local Read Enable Register For Remaining-Count STA Path

New STA symptom:

- Efinity final STA confirmed the previous `capture_count_q[*] -> sample_mem*.RE` path was gone.
- The new worst path still ended at Sample RAM RE.
- New failing startpoints included:
  - `readout_remaining_q[2]`
  - `readout_remaining_q[4]`
  - `read_remaining_q[2]`
  - `packed_remaining_q[4]`
  - `packed_remaining_q[8]`
  - `packed_remaining_q[16]`
  - `packed_remaining_q[28]`
  - `cmd_q[42]`
- Reported timing improved from -4.104 ns / 70.902 MHz to about -3.062 ns / 76.558 MHz, but Sample RAM RE was still the endpoint.

RTL trace:

- `ram_read_req_q` is still generated in the main app always block.
- The request-generation branches are:
  - legacy `CMD_READ`: checks `capture_done_q` and `read_remaining_q`, then asserts `ram_read_req_q`;
  - streaming readout prefetch: checks `readout_remaining_q != 0` plus prefetch/sample-valid state, then asserts `ram_read_req_q`;
  - packed readout prefetch: checks `packed_can_fetch_w`, which includes `packed_remaining_q != 0`, then asserts `ram_read_req_q`;
  - packed completion restore path: checks `packed_remaining_q == 0` after a send.
- `cmd_q[42]` reaches the request path through `cmd_w = cmd_q[47:40]`, command decode, and `cmd_blocks_stream_w`.
- Therefore multiple independent app conditions were still multiplexed into the single `ram_read_req_q` pulse.
- Even though `ram_read_req_q` is registered, flattening and RAM enable inference still left the app-side request-generation cone as the critical path to the RAM RE endpoint.

Fix:

- Added a RAM-local read command stage inside `openlogicbit_sample_ram`:

```verilog
reg                         read_en_q;
reg                         read_page_q;
reg [PAGE_DEPTH_W-1:0]      read_offset_q;
```

- The RAM wrapper now captures `read_req_i`, `read_page_i`, and `read_offset_i` first.
- The actual memory read is driven one cycle later by the local `read_en_q/read_page_q/read_offset_q` registers.
- Added one extra data-valid stage in the app readout pipelines:
  - `readout_ram_valid_q`
  - `packed_ram_valid_q`
  - `CMD_READ_WAIT2` for legacy single-sample reads
- This prevents stale RAM output from being consumed after inserting the RAM-local request stage.
- Packed prefetch now waits for `!packed_ram_valid_q` as well as the existing prefetch/sample-valid guards.

Expected timing impact:

- `readout_remaining_q`, `read_remaining_q`, `packed_remaining_q`, and `cmd_q` now feed only the app-side `ram_read_req_q` register.
- The Sample RAM RE should be driven by the local RAM wrapper register `read_en_q`.
- If Sample RAM RE remains a top endpoint, the expected startpoint should be `u_sample_ram/read_en_q`, not app counters or command registers.

Functional impact:

- Adds one internal read-latency cycle to:
  - legacy `CMD_READ`;
  - streaming bulk sample readout;
  - packed page readout.
- No packet format changes.
- No capture timing changes.
- Bulk readout is slower by one internal cycle per fetch in simulation, but still dominated by RAH transport on hardware.
- Reset/abort clear the new valid stages.

Verification:

- Assertion-enhanced app-only bulk read test:

```text
PASS sent=20 samples=16
```

- Assertion-enhanced legacy per-sample read test:

```text
PASS legacy_samples=2
```

- Top-level response bridge test:

```text
PASS rx_sent=20 rx_samples=16
```

- The enhanced app tests check:
  - one app read request per requested sample;
  - one RAM-local read enable per requested sample;
  - no read request after readout is done;
  - sample packet indices;
  - first/last sample sequence;
  - readout remaining counters after completion.

Required Efinity validation:

- Rebuild and rerun final STA.
- Check whether any top path still ends at `u_openlogicbit/u_sample_ram/sample_mem*.RE`.
- If it does, verify the startpoint is the RAM-local `read_en_q` path rather than `readout_remaining_q`, `read_remaining_q`, `packed_remaining_q`, or `cmd_q`.
- Record new WNS, new maximum analyzed `system_clk` frequency, and the new critical startpoint/endpoint.

## Issue: Status Response and RAM Read Data Paths Still Limit 100 MHz

Observed:

- After registering Sample RAM read enable locally, Efinity STA improved to:
  - maximum analyzed `system_clk` frequency: 86.237 MHz
  - worst setup slack: -1.596 ns
  - worst hold slack: +0.217 ns
- The previous app-counter/command-register paths into `sample_mem*.RE` were no longer reported.
- New group 1 critical path:
  - start: `u_openlogicbit/cmd_q[37]~FF`
  - end: `u_openlogicbit/ctrl_frame_q[10]~FF`
  - slack: -1.596 ns
  - logic levels: 8
- Related starts included `cmd_q[36]`, `cmd_q[38]`, and `cmd_q[39]`.
- New group 2 critical paths started at Sample RAM output pins and ended at `memory_read_sample_w[*]`.
- The STA reported a 6.487 ns RAM output delay plus three or four LUT/routing stages.

RTL source:

- `cmd_q[39:32]` is decoded as `arg_w`.
- `cmd_q[39:36]` affects `ctrl_frame_q[10]` through the `CMD_STATUS` branch:

```verilog
CMD_STATUS:
    queue_control_response({RESP_STATUS, status_flags_w, status_value(arg_w)});
```

- `status_value(arg_w)` is a wide selector over several 32-bit status counters and feeds the low 32 bits of the response frame.
- `ctrl_frame_q[10]` is therefore driven by a command-argument-selected status-value mux in the same cycle as command execution.
- `memory_read_sample_w` is a wire driven by `u_sample_ram.read_sample_o`.
- The RAM wrapper selected between `sample_mem0` and `sample_mem1` output data in the same always block that registered `read_sample_o`.

Fix:

- Added a prepared status response stage:
  - `status_flags_q`
  - `status_value_q`
  - `CMD_STATUS_SEND`
- `CMD_STATUS` now registers the status flags/value first, then queues the response from those registered values on the following internal command FSM cycle.
- Added a RAM-local post-read output stage:
  - `read_result_valid_q`
  - `read_result_page_q`
  - `read_sample0_q`
  - `read_sample1_q`
- The RAM wrapper now reads both banks into local bank-output registers, then selects the already-registered bank data one cycle later.
- Added one more app-side read-valid stage:
  - `readout_data_valid_q`
  - `packed_data_valid_q`
  - `CMD_READ_WAIT3` for legacy single-sample reads
- This preserves data/valid alignment after the extra RAM-local output stage.

Functional impact:

- `CMD_STATUS` gains one internal command-processing cycle.
- Legacy `CMD_READ` gains one internal wait state.
- Streaming and packed readout gain one internal data-valid stage.
- Packet formats and command opcodes are unchanged.
- Capture write timing is unchanged.

Verification:

- The first simulation after adding the RAM output stage caught stale sample alignment:
  - first sample was stale zero;
  - second sample jumped to the live RAM value.
- Adding the extra app-side valid stage fixed the alignment.
- Passing tests:

```text
PASS sent=20 samples=16
PASS legacy_samples=2
PASS status_response
PASS rx_sent=20 rx_samples=16
```

- App tests now also count the RAM-local `read_result_valid_q` stage.
- Active Efinity RTL syntax/elaboration passes locally with the existing generated FIFO warnings.

Required Efinity validation:

- Rebuild and rerun final STA.
- Check whether `cmd_q[*] -> ctrl_frame_q[*]` remains a top path.
- Check whether Sample RAM RDATA -> `memory_read_sample_w[*]` remains a top path.
- Record new WNS, new maximum analyzed `system_clk` frequency, and any moved critical path.

Efinity validation result:

- User rebuilt in Efinity after this fix and reported worst setup slack improved to -0.329 ns.
- Timing is not fully closed yet, but this confirms the status-response staging and RAM output-register staging improved the current bottleneck.

## Issue: Capture Completion Arithmetic Feeds Readout Initialization

Observed:

- After the status-response and RAM-output staging fixes, Efinity STA improved to:
  - maximum analyzed `system_clk` frequency: 96.815 MHz
  - worst setup slack: -0.329 ns
  - worst hold slack: +0.086 ns
- The previous `cmd_q[36:39] -> ctrl_frame_q[10]` and Sample RAM RDATA -> `memory_read_sample_w[*]` paths were no longer in the top reported paths.
- New worst path:
  - start: `u_openlogicbit/capture_count_q[2]~FF`
  - end: `u_openlogicbit/read_index_q[19]~FF`
  - slack: -0.329 ns
  - logic levels: 8
- Other top paths started from `capture_count_q` bits and ended at `read_index_q[*]` or `read_remaining_q[*]`.

RTL source:

- The non-continuous capture completion branch used `capture_count_q + 1` both as a stop condition and as readout initialization data:

```verilog
if (capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1} >= target_count_w)
begin
    capture_active_q <= 1'b0;
    capture_done_q   <= 1'b1;
    read_ptr_q       <= {SAMPLE_DEPTH_W{1'b0}};
    read_index_q     <= 32'd0;
    read_remaining_q <= capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
end
```

- `capture_count_q` is `SAMPLE_DEPTH_W+1` bits and unsigned.
- The constant was explicitly sized to `SAMPLE_DEPTH_W+1`.
- `target_count_w` is also `SAMPLE_DEPTH_W+1` bits and unsigned.
- The same adder/comparator result controlled a branch that assigned both `read_index_q` and `read_remaining_q`, explaining why the STA report showed shared logic before branching to those destinations.

Fix:

- Added a registered terminal capture threshold:
  - `target_last_q`
  - `requested_value_last_w`
- The threshold is computed when the target sample count is configured, not in the live sample path.
- Replaced the live `capture_count_q + 1 >= target_count_w` test with:

```verilog
if (capture_count_q == target_last_q)
```

- Replaced `read_remaining_q <= capture_count_q + 1` with:

```verilog
read_remaining_q <= target_count_w;
```

- Removed the capture-completion assignments to `read_ptr_q` and `read_index_q`; they are already reset by `reset_app_state()` when capture is armed.

Expected timing impact:

- Removes the live `capture_count_q + 1` adder from the capture-completion condition.
- Removes the `capture_count_q` data path into `read_remaining_q`.
- Removes the capture-completion mux/control path into `read_index_q`.
- The remaining live condition is an equality compare against a precomputed registered terminal count.

Functional impact:

- No command or packet format changes.
- No added FSM state or readout latency.
- Immediate capture still captures exactly the requested number of samples.
- `CMD_SET_COUNT` value 0 still clamps to full depth.
- Full-depth capture still wraps the write pointer naturally.

Verification:

- Preserved passing tests:

```text
PASS sent=20 samples=16
PASS legacy_samples=2
PASS status_response
PASS rx_sent=20 rx_samples=16
```

- Added boundary coverage:

```text
PASS capture_boundaries
```

- The boundary test checks:
  - reset state has `capture_count_q = 0`, `read_remaining_q = 0`, and `read_index_q = 0`;
  - requested count 1;
  - requested count at maximum capture depth;
  - requested count 0 clamped to maximum capture depth;
  - correct `read_remaining_q` load;
  - correct `read_index_q` initialization and final value;
  - write pointer wrap at maximum depth;
  - first-to-final sample sequencing without off-by-one errors.

Required Efinity validation:

- Rebuild and rerun final STA.
- Check whether `capture_count_q -> read_index_q/read_remaining_q` remains.
- Record new WNS, new maximum analyzed `system_clk` frequency, and the new critical startpoint/endpoint.
- Do not declare 100 MHz closure until system-clock setup slack is at least 0.000 ns, preferably with about +0.300 ns margin.

Efinity validation result:

- User rebuilt in Efinity after this fix and reported worst setup slack of -0.774 ns.
- This did not improve timing versus the prior -0.329 ns result, so this patch is functionally valid but not the preferred timing direction unless a later change benefits from the simplified capture-completion structure.

## Issue: Stall Counter Maximum Update Becomes Critical

Observed:

- After the capture-completion arithmetic change, Efinity STA reported:
  - maximum analyzed `system_clk` frequency: 92.816 MHz
  - worst setup slack: -0.774 ns
  - worst hold slack: +0.086 ns
- The previous `capture_count_q -> read_index_q/read_remaining_q` path was no longer among the top reported paths.
- New top paths all started at `current_stall_samples_q[1]` and ended at different bits of `max_stall_samples_q`.
- Worst path:
  - start: `u_openlogicbit/current_stall_samples_q[1]~FF`
  - end: `u_openlogicbit/max_stall_samples_q[25]~FF`
  - logic levels: 8

RTL source:

- The continuous-stall accounting branch incremented the current counter and used the same next value in a same-cycle wide comparison and max-counter assignment:

```verilog
dropped_sample_count_q  <= dropped_sample_count_q + 32'd1;
current_stall_samples_q <= current_stall_next_w;
if (current_stall_next_w > max_stall_samples_q)
    max_stall_samples_q <= current_stall_next_w;
```

- `current_stall_samples_q` and `max_stall_samples_q` are 32-bit unsigned registers.
- `current_stall_next_w` is:

```verilog
wire [31:0] current_stall_next_w = current_stall_samples_q + 32'd1;
```

- The critical path therefore contained:
  - 32-bit increment;
  - 32-bit greater-than comparison;
  - update muxing into many `max_stall_samples_q` destination bits.
- That explains why one source bit appeared to feed many destination bits and why the shared late net had high fanout.

Fix:

- Added a one-cycle registered maximum-update candidate:
  - `stall_max_candidate_q`
  - `stall_max_update_q`
- During a stall cycle:

```verilog
stall_max_candidate_q   <= current_stall_next_w;
stall_max_update_q      <= (current_stall_next_w > max_stall_samples_q);
```

- On the following cycle:

```verilog
if (stall_max_update_q)
    max_stall_samples_q <= stall_max_candidate_q;
stall_max_update_q <= 1'b0;
```

Expected timing impact:

- Removes the direct `current_stall_samples_q + compare -> max_stall_samples_q[*]` path.
- The wide comparator now ends at the single `stall_max_update_q` register instead of all max-counter destination bits.
- `max_stall_samples_q` loads from a registered candidate with no same-cycle comparison in front of it.

Functional impact:

- `current_stall_samples_q` remains exact each stall sample.
- `max_stall_samples_q` updates one internal cycle after a new maximum candidate is detected.
- Reset clears the current, max, candidate, and update flag.
- Existing abort behavior is preserved: abort stops capture/pause/page-wait state but does not clear stall counters.
- No packet format or command protocol changes.
- Overflow remains wrapping 32-bit counter behavior; the max counter can report `0xffffffff`.

Verification:

- Preserved passing tests:

```text
PASS sent=20 samples=16
PASS legacy_samples=2
PASS status_response
PASS rx_sent=20 rx_samples=16
PASS capture_boundaries
```

- Added stall-counter coverage:

```text
PASS stall_counters
```

- The stall-counter test checks:
  - stall length 0;
  - stall length at least 1;
  - multiple separate stall runs;
  - a new maximum stall run;
  - a shorter stall run after a previous maximum;
  - 32-bit wrap/overflow near `0xffffffff`;
  - reset during a stall;
  - abort during a stall preserves existing counter-retention behavior while stopping the active stall.

Required Efinity validation:

- Rebuild and rerun final STA.
- Check whether `current_stall_samples_q -> max_stall_samples_q` remains.
- Record new WNS, new maximum analyzed `system_clk` frequency, and the new critical path.
- Do not declare 100 MHz closure until system-clock setup slack is at least 0.000 ns.

Efinity validation result:

- User rebuilt in Efinity after this fix and reported:
  - maximum analyzed `system_clk` frequency: 99.850 MHz
  - worst setup slack: -0.015 ns
  - worst hold slack: +0.214 ns
- Timing is still not formally closed, but the design is within 15 ps of the 100 MHz target.

## Issue: Response Backpressure Feeds Stream Frame Clock Enable

Observed:

- Efinity STA reported the new worst path:
  - start: `openlogicbit_resp_req_sys~FF`
  - end: `u_openlogicbit/stream_frame_q[15]~FF|CE`
  - worst setup slack: -0.015 ns
  - logic levels: 6
- Related endpoints were other `stream_frame_q[*].CE` pins.
- The report showed high fanout around the shared CE path:
  - `n6208`: 42 pins
  - `ceg_net616`: 43 pins
- The endpoint was the clock-enable pin, not the data input.

RTL source:

- In `top.v`, `openlogicbit_resp_req_sys` contributes to app backpressure through:

```verilog
wire openlogicbit_resp_pending_sys =
    openlogicbit_resp_req_sys ^ openlogicbit_resp_ack_sys_sync[2];

assign openlogicbit_resp_fifo_backpressure =
    openlogicbit_resp_pending_sys | openlogicbit_send_data;
```

- That signal is connected to the app as `wr_fifo_full`.
- In `openlogicbit_rah_app.v`, the stream-frame producer used:

```verilog
wire stream_drain_w = !ctrl_valid_q && stream_valid_q && !wr_fifo_full;
wire stream_ready_w = !stream_valid_q || stream_drain_w;
```

- `stream_ready_w` controlled both streaming and packed updates to `stream_frame_q`.
- Because `stream_drain_w` included `wr_fifo_full`, and `wr_fifo_full` came from the top-level response handshake, synthesis inferred a shared CE for all `stream_frame_q` bits that included the long backpressure path.

Fix:

- Removed same-cycle drain/refill from the stream-frame producer:

```verilog
wire stream_ready_w = !stream_valid_q;
```

- `stream_frame_q` now loads only when the local stream buffer is empty.
- The existing send path still drains `stream_valid_q` when output backpressure is clear.

Expected timing impact:

- Removes `openlogicbit_resp_req_sys/openlogicbit_resp_fifo_backpressure` from the `stream_frame_q` load-enable path.
- Reduces the high-fanout CE cone for `stream_frame_q`.

Functional impact:

- Adds one internal bubble between streamed/packed response frames when the stream buffer drains.
- No packet format changes.
- No response-frame ordering changes.
- No dropped-frame behavior changes.
- Bulk readout and packed readout may be slightly slower internally, but transport remains the dominant bottleneck.

Verification:

- Preserved passing tests:

```text
PASS sent=20 samples=16
PASS legacy_samples=2
PASS status_response
PASS rx_sent=20 rx_samples=16
PASS capture_boundaries
PASS stall_counters
```

- Strengthened `tb_openlogicbit_response_bridge` to check:
  - `stream_frame_q` remains stable during response backpressure;
  - sample response frames are not duplicated or skipped;
  - first sample response index is 0;
  - last sample response index is 15.

Required Efinity validation:

- Rebuild and rerun final STA.
- Check whether `openlogicbit_resp_req_sys -> stream_frame_q[*].CE` remains.
- Record new WNS, new maximum analyzed `system_clk` frequency, and the new critical path.
- Timing closure requires system-clock setup slack >= 0.000 ns; preferred margin is at least +0.200 ns.

Efinity validation result:

- User rebuilt in Efinity after this fix and reported:
  - maximum analyzed `system_clk` frequency: 97.742 MHz
  - analyzed period: 10.231 ns
  - worst setup slack: -0.231 ns
  - worst hold slack: +0.119 ns
- The previous `openlogicbit_resp_req_sys -> stream_frame_q[*].CE` path was no longer in the top reported paths.
- Overall timing regressed in that placement, so this change should be compared against the original same-cycle stream drain/refill implementation after the next page-count fix.

## Issue: Activity-State Command Branches Feed Page 0 Sample Count Clear

Observed:

- Efinity STA reported the new worst path:
  - start: `u_openlogicbit/readout_active_q~FF`
  - end: `u_openlogicbit/page0_sample_count_q[2]~FF`
  - worst setup slack: -0.231 ns
  - logic levels: 6
- Related paths began at `capture_active_q` and `packed_readout_active_q` and ended at other `page0_sample_count_q` bits.
- The report showed a shared high-fanout net:
  - `n6149`: about 305 pins
  - `n6387`: about 33 pins

RTL source:

- The page 0 count register is assigned from several branches in the main app sequential block:

```verilog
reset_app_state();
page0_sample_count_q <= 32'd0;

if (capture_write_valid_w && continuous_mode_q && !write_page_q)
    page0_sample_count_q <= page0_sample_count_q + 32'd1;

if (page_write_offset_q == {PAGE_DEPTH_W{1'b1}} && write_page_q)
    page0_sample_count_q <= 32'd0;

if (cmd_w == CMD_STOP && !write_page_q)
    page0_sample_count_q <= {{(32-PAGE_DEPTH_W){1'b0}}, page_write_offset_q};
```

- The failing command-side path came from successful `CMD_ARM` and `CMD_CONT_START`.
- Before the fix, those command branches used activity-state registers to choose between an error response and a successful branch that called `reset_app_state()`, which clears `page0_sample_count_q`.

Original structure:

```verilog
CMD_ARM:
begin
    if (capture_active_q)
        queue_control_response({RESP_ERROR, CMD_ARM, 24'b0, ERR_BUSY});
    else
    begin
        reset_app_state();
        capture_active_q <= 1'b1;
        queue_control_response({RESP_ACK, CMD_ARM, target_32_w});
    end
end

CMD_CONT_START:
begin
    if (capture_active_q || readout_active_q || packed_readout_active_q)
        queue_control_response({RESP_ERROR, CMD_CONT_START, 24'b0, ERR_BUSY});
    else
    begin
        reset_app_state();
        continuous_mode_q <= 1'b1;
        capture_active_q  <= 1'b1;
        page0_sample_count_q <= 32'd0;
        queue_control_response({RESP_ACK, CMD_CONT_START, page_depth_w});
    end
end
```

- This let `readout_active_q`, `capture_active_q`, and `packed_readout_active_q` feed the priority mux selecting the next value of `page0_sample_count_q`.
- The same command accept/busy decision also fed many other destination registers, which matches the high fanout reported by STA.

Fix:

- Added two command states:

```verilog
localparam CMD_ARM_START = 4'd10;
localparam CMD_CONT_RUN  = 4'd11;
```

- `CMD_ARM` and `CMD_CONT_START` now use the activity-state bits only to choose busy error versus the next command state.
- The actual `reset_app_state()` call and `page0_sample_count_q` clear happen one internal command-FSM cycle later under `cmd_state_q`, not directly under the activity-state condition.

Expected timing impact:

- Removes `readout_active_q/capture_active_q/packed_readout_active_q` from the direct data-select cone feeding `page0_sample_count_q`.
- Replaces a wide command-side reset mux input with a registered command state decision.
- Should reduce the shared high-fanout condition feeding the page-count destination mux.

Functional impact:

- Successful `CMD_ARM` and `CMD_CONT_START` responses are delayed by one internal `system_clk` command-FSM cycle.
- Busy-error behavior remains same-cycle.
- Capture start and continuous start are delayed by the same one internal cycle as the ACK.
- No packet format changes.
- No change to capture sample ordering, page switching, legacy readout, or packed page-readout format.
- Stream throughput is unchanged by this page-count fix. The separate stream-ready bubble from the previous entry remains present in this version.

Verification:

- Preserved passing tests:

```text
PASS sent=20 samples=16
PASS legacy_samples=2
PASS status_response
PASS rx_sent=20 rx_samples=16
PASS capture_boundaries
PASS stall_counters
```

Required Efinity validation:

- Rebuild and rerun final STA.
- Check whether `readout_active_q/capture_active_q/packed_readout_active_q -> page0_sample_count_q` remains.
- Check whether the old `openlogicbit_resp_req_sys -> stream_frame_q[*].CE` path returns.
- Compare this version against a build that restores same-cycle `stream_ready_w = !stream_valid_q || stream_drain_w` while keeping the page-count command staging.
- Record new WNS, new maximum analyzed `system_clk` frequency, and the new critical path.
- Timing closure requires system-clock setup slack >= 0.000 ns; preferred margin is at least +0.200 ns.

Efinity validation result:

- User rebuilt in Efinity after this fix and reported:
  - worst setup slack: +0.256 ns
- This meets the 100 MHz `system_clk` setup target with positive margin.
- Hold timing was already passing in the prior report and should still be checked in the archived final STA.

## Open Issues

- Archive the final Efinity timing report for the +0.256 ns setup-slack build.
- Continuous mode is lossy under slow host readout unless buffering/readout bandwidth is improved.
- Legacy read command path still needs protocol review if required.
- External asynchronous bus coherency requires more than simple double-flop synchronization.
- `system_clk` must be connected to a valid 100 MHz board/PLL clock in Efinity peripheral/clock setup.
