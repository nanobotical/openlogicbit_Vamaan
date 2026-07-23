# FPGA Logic Analyzer Architecture Assignment

This document converts the reference logic analyzer into an engineering assignment. Do not copy an existing RTL implementation. Use this as an architectural review guide while designing your own analyzer from first principles.

The order moves from system-level decisions to progressively harder implementation details. For every subsystem, separate fixed requirements from implementation choices. A good design should be explainable at block-diagram level, timing level, and failure-mode level.

## 1. System Architecture

Why it exists: The system architecture defines how sampling, trigger detection, memory storage, host control, and readout fit together without creating timing-critical spaghetti.

Problem solved: A logic analyzer must sample pins at a fixed rate, decide when to stop or stream, preserve useful history, and expose data to software without corrupting capture timing.

Responsibilities: Define clocks, reset behavior, host protocol boundaries, capture data path, memory ownership, status reporting, and mode interactions.

Receives: External sample inputs, system clock, reset, host commands, optional trigger configuration, and memory/readout backpressure.

Produces: Captured samples, status flags, error reports, stream data, capture completion events, and debug counters.

Guarantees: Sampling behavior is deterministic for a configured mode; host activity must not perturb active capture except where documented, such as continuous buffer overrun.

Timing requirements: The live capture path must meet the sample clock period. At 100 MHz, every write-enable, address, sample-data, and control path into RAM must fit within 10 ns with margin.

Corner cases: Reset during capture, abort during readout, host arms while busy, trigger never occurs, trigger occurs immediately, host reads before done, and capture count larger than memory.

Common mistakes: Mixing command decode directly into live capture control, allowing readout paths to affect write timing, relying on unsized constants, and adding wide arithmetic on the RAM enable path.

Neighbor interactions: Owns the contracts between capture controller, trigger engine, RAM subsystem, command processor, and stream/readout interface.

Tradeoffs: A monolithic RTL block is simple to simulate but hard to close timing. A modular design is easier to reason about but requires careful interface contracts.

Commercial practice: Commercial analyzers split acquisition hardware from host protocol. Fast capture hardware is deterministic; software configures and drains data asynchronously.

Fixed requirements: Stable sample rate, coherent channel capture, documented trigger behavior, deterministic reset/abort, and bounded memory behavior.

Implementation choices: Single module versus submodules, ping-pong versus circular memory, streaming versus capture-then-read, timestamp format, compression, and command protocol details.

Assignment:

- Functional requirements: Draw a block diagram with capture controller, sampler, trigger engine, memory writer, memory reader, command processor, status/error block, and CDC boundaries.
- Acceptance criteria: Every signal crossing between blocks has a named owner, direction, clock domain, width, and valid/ready or enable convention.
- Edge cases to support: Reset, abort, re-arm, no trigger, immediate trigger, memory full, read while empty, stream backpressure.
- Questions before RTL: Which clock owns each block? What state may software modify while capture is active? What does "done" mean in each mode?
- Review checklist: No block has hidden ownership of another block's state; every mode has a state diagram; every RAM access has one writer and a defined read policy.

## 2. Capture Controller

Why it exists: The capture controller is the state machine that decides whether the analyzer is idle, armed, capturing pre-trigger history, capturing post-trigger data, streaming, done, or aborted.

Problem solved: Sampling hardware needs a single authority for when samples are accepted and when acquisition stops.

Responsibilities: Arm capture, start/stop sampling, count accepted samples, handle mode transitions, expose done/busy flags, and coordinate trigger/post-trigger behavior.

Receives: Arm/abort/reset commands, trigger-hit signal, sample-valid tick, configured sample count, pre/post settings, memory-full signals, and streaming backpressure.

Produces: capture_active, capture_done, sample_accept, capture_count, mode state, memory-write request, readout-ready indication, and status flags.

Guarantees: Each accepted sample updates capture counters exactly once. Done is asserted only after the configured terminal condition is met.

Timing requirements: The accept path should be shallow. Prefer registered mode state plus simple comparisons or countdowns.

Corner cases: Trigger on first sample, requested count of zero, requested count above memory depth, abort on same cycle as trigger, and sample tick divider disabled or set to fastest rate.

Common mistakes: Recomputing "remaining samples" using wide subtraction every cycle, double-counting the trigger sample, writing one extra sample after done, and allowing command writes to partially update active state.

Neighbor interactions: Consumes trigger-engine hits, drives sampler acceptance, drives memory writer, and reports state to command/status logic.

Tradeoffs: A single FSM is easy to inspect; separate mode-specific FSMs reduce muxing but complicate shared state.

Commercial practice: Acquisition controllers are usually mode-specific microarchitectures with strict event ordering and extensive status counters.

Fixed requirements: Deterministic transition order, no sample writes after done, and well-defined behavior for abort/reset.

Implementation choices: Explicit FSM, encoded control flags, countdown-based termination, or event-driven microsequencer.

Assignment:

- Functional requirements: Implement states for idle, armed/pre-trigger, post-trigger, continuous/streaming if supported, done, and error/abort handling.
- Acceptance criteria: A waveform trace can prove one and only one sample is accepted per sample tick while active.
- Edge cases to support: Trigger and abort same cycle; trigger before pre-buffer fills; capture reaches requested count before post count.
- Questions before RTL: Does trigger evaluation happen before or after writing the current sample? Is the trigger sample included?
- Review checklist: State transitions are registered; RAM enable is not generated by a deep FSM condition; all terminal conditions are mutually understandable.

## 3. Sampling Pipeline

Why it exists: The sampling pipeline captures input pins coherently and presents stable sample words to the capture and trigger logic.

Problem solved: External pins may arrive with skew or relative to a different clock. Directly feeding them into trigger/memory logic risks metastability or inconsistent bus values.

Responsibilities: Register input channels, optionally synchronize them, align channel words, apply sample decimation, and provide sample_valid/sample_word.

Receives: Raw channel inputs, sample clock, optional external qualifier, decimation divisor, and reset.

Produces: Registered sample word, previous sample word, sample_valid tick, and optional metastability/debug counters.

Guarantees: A sample word corresponds to one capture instant according to the analyzer's clocking contract.

Timing requirements: Input capture should be local and fast. Downstream logic should consume registered samples, not raw pins.

Corner cases: Asynchronous input transitions near clock edge, all channels toggling at once, input pin skew, sample divisor changes while active, and disabled channels.

Common mistakes: Double-flopping a multi-bit bus and assuming it creates coherency; sampling raw pins in multiple places; changing decimator during capture without reset.

Neighbor interactions: Feeds trigger engine and memory writer. May receive enable/tick from capture controller.

Tradeoffs: Single-register capture preserves timing but has metastability risk for asynchronous sources. Two-stage synchronizers reduce metastability but add latency and do not guarantee multi-bit bus coherency. Source-synchronous capture is better for external high-speed buses.

Commercial practice: Logic analyzers sample with a dedicated acquisition clock and calibrated input front ends; advanced units use input delay calibration and threshold comparators.

Fixed requirements: All channels in a stored sample are from the same pipeline stage.

Implementation choices: One-stage register, two-stage synchronizer, oversampling, per-channel delay alignment, external clock mode, or input qualifier.

Assignment:

- Functional requirements: Build a sample pipeline that emits registered `sample_word_q`, `sample_prev_q`, and `sample_valid`.
- Acceptance criteria: Trigger and memory see the same sample word for a given accepted sample.
- Edge cases to support: First sample has no previous sample; sample divider rollover; reset during divider countdown.
- Questions before RTL: Are inputs synchronous to system_clk? Is bus coherency required or only per-channel edge visibility?
- Review checklist: No raw input is used outside the sampler; trigger and RAM data share the same registered sample.

## 4. Trigger Engine

Why it exists: The trigger engine decides when an interesting condition occurs.

Problem solved: Capturing blindly wastes memory. Triggering lets the analyzer preserve context around an event.

Responsibilities: Compare current and previous sample values against trigger masks, values, and edge modes.

Receives: sample_word, previous_sample_word, sample_valid, trigger mode, mask, value, edge selection, and arm qualification.

Produces: trigger_match, trigger_valid, optional trigger_channel_flags, and debug match state.

Guarantees: A trigger hit corresponds to a documented sample index and is asserted for exactly one accepted sample unless designed otherwise.

Timing requirements: Mask/value/edge logic should be shallow or pipelined. Wide trigger comparisons may need staged reduction.

Corner cases: Empty trigger mask, first sample before previous sample is valid, simultaneous rising/falling on different channels, value trigger already true at arm, and trigger disabled.

Common mistakes: Letting trigger fire before pre-trigger history is valid, using previous sample before initialization, and mixing trigger comparison with post-count termination in one deep condition.

Neighbor interactions: Receives samples from sampler and an armed signal from capture controller; returns trigger_hit to capture controller.

Tradeoffs: Combinational trigger is low latency but can be timing-heavy. Registered trigger adds one sample latency but improves timing and observability.

Commercial practice: Trigger engines are often pipelined and support multiple levels, pattern sequencing, glitch triggers, and protocol triggers.

Fixed requirements: Trigger sample definition must be explicit.

Implementation choices: Edge-only, value-only, per-channel OR, full bus equality, multi-stage trigger, or programmable trigger sequencer.

Assignment:

- Functional requirements: Implement value, high, low, rising, and falling trigger modes with mask support.
- Acceptance criteria: Unit tests prove trigger timing for first valid sample, masked channels, and simultaneous bit changes.
- Edge cases to support: mask zero, previous sample invalid, trigger already active at arm, and trigger on the same sample that fills pre-buffer.
- Questions before RTL: Does trigger detect "condition true" or "condition became true"? Can multiple channels trigger independently?
- Review checklist: Trigger output is registered or timing-reviewed; first-sample behavior is specified; trigger sample index is documented.

## 5. Pre-Trigger Capture

Why it exists: Pre-trigger capture preserves samples that occurred before the trigger.

Problem solved: Debugging usually requires context before the event, not only after it.

Responsibilities: Maintain recent sample history, track how much valid history exists, and identify the chronological start point after trigger.

Receives: accepted samples, write pointer, configured pre-trigger count, trigger_hit, and memory depth.

Produces: pre_valid_count, trigger/start pointer, and history window metadata.

Guarantees: On trigger, the reported pre-trigger window is the newest available history up to the requested size.

Timing requirements: Do not compute wide pointer subtraction on the RAM write-enable path. Compute start pointer on trigger or pipeline it.

Corner cases: Trigger before enough history, memory wraps, pre count zero, pre count equals memory depth minus one, and trigger at pointer zero.

Common mistakes: Off-by-one around trigger sample, subtracting pre count every cycle unnecessarily, and returning invalid old RAM contents before buffer fills.

Neighbor interactions: Uses memory writer's pointer and capture controller's trigger event; informs readout where chronological data begins.

Tradeoffs: Circular buffer is natural for pre-trigger history; linear pre-fill is simpler but cannot keep latest history without shifting or wrap logic.

Commercial practice: Circular pre-trigger buffers are standard; high-end analyzers expose configurable pre/post split.

Fixed requirements: Must define whether pre count excludes or includes trigger sample.

Implementation choices: Circular RAM, ping-pong pages with metadata, FIFO history, or dual-buffer snapshot.

Assignment:

- Functional requirements: Store the latest N pre-trigger samples and produce a chronological start pointer at trigger.
- Acceptance criteria: Tests cover trigger before full, trigger after wrap, and pre count zero.
- Edge cases to support: pointer wrap, requested pre larger than captured count, trigger exactly when write_ptr wraps.
- Questions before RTL: Should early triggers be accepted with fewer pre samples or ignored until history is full?
- Review checklist: No invalid samples returned; trigger sample is not counted twice; start pointer math is isolated from RAM enable timing.

## 6. Post-Trigger Capture

Why it exists: Post-trigger capture records what happens after the event.

Problem solved: An event's consequence is often more important than the event itself.

Responsibilities: Count accepted samples after trigger and terminate capture at the requested count or total sample limit.

Receives: trigger event, sample_valid, configured post count, total requested count, and abort/reset.

Produces: post_remaining/post_count, capture_done, final count, and final write pointer.

Guarantees: Exactly the configured number of post-trigger samples are captured according to the documented trigger-sample convention, unless memory/total limits end earlier.

Timing requirements: Use countdown or registered post_count comparison. Avoid subtracting total-count minus pre-count every sample.

Corner cases: post count zero, total requested count reached at trigger, abort during post, and sample tick gaps due decimation.

Common mistakes: Capturing one too many post samples, stopping before writing the final sample, and comparing stale count values incorrectly.

Neighbor interactions: Driven by capture controller; updates memory writer and readout metadata.

Tradeoffs: Countdown counters are timing-friendly; absolute count comparisons are easier to reason about but can create wider paths.

Commercial practice: Post-trigger acquisition commonly uses a countdown initialized at trigger.

Fixed requirements: Stop condition must be exact and testable.

Implementation choices: post_remaining countdown, post_count increment, or total_count terminal compare.

Assignment:

- Functional requirements: Implement post-trigger counting with a clear trigger-sample inclusion rule.
- Acceptance criteria: Waveform tests prove post=0, post=1, and post=N behavior.
- Edge cases to support: trigger and requested total completion on same sample, reset/abort during post, and divider gaps.
- Questions before RTL: Is the trigger sample part of post count or separate from both pre and post?
- Review checklist: Terminal condition uses registered values consistently; no write after done; no final sample lost.

## 7. Memory Organization

Why it exists: Memory stores captured samples at acquisition speed and later serves them to the host.

Problem solved: Host readout is usually much slower and burstier than sample acquisition.

Responsibilities: Define depth, width, banking, read/write ports, address mapping, and chronological reconstruction metadata.

Receives: write enable, write address, sample data, read request/address, bank select, mode, and reset/init if needed.

Produces: read sample, ready/valid flags, page status, and optional memory error flags.

Guarantees: Writes occur exactly once per accepted sample. Reads return the requested stored sample after documented latency.

Timing requirements: RAM enable, address, bank, and data should be registered before the RAM. Avoid deep logic into RAM RE/WE pins.

Corner cases: Read and write same address, bank switch, memory full, wraparound, and partial final page.

Common mistakes: Inferring distributed memory accidentally, mixing async read with sync write unpredictably, and letting readout muxes sit on capture write paths.

Neighbor interactions: Written by capture controller/memory writer; read by stream/readout interface; configured by architecture constants.

Tradeoffs: Single RAM is simple but creates read/write conflicts. True dual-port RAM helps but requires collision rules. Ping-pong banks simplify streaming but can drop pages if host is slow. Circular RAM maximizes history but needs reconstruction metadata.

Commercial practice: Acquisition memory is banked and deeply buffered; readout is decoupled from acquisition through DMA or packet FIFOs.

Fixed requirements: Depth/width, collision behavior, read latency, and chronological mapping must be specified.

Implementation choices: Single-port RAM, simple dual-port RAM, true dual-port RAM, ping-pong pages, circular buffer, external DDR, or cache FIFO.

Assignment:

- Functional requirements: Specify RAM width, depth, bank count, read latency, and collision behavior.
- Acceptance criteria: A memory model test proves write/read order, wraparound, and bank transitions.
- Edge cases to support: same-cycle read/write, last address to first address, partial page readout, and reset while page ready.
- Questions before RTL: Is continuous no-drop required? If yes, what sustained host bandwidth is guaranteed?
- Review checklist: RAM control inputs are registered; memory mapping is documented; no high-fanout control feeds multiple RAM banks unregistered.

## 8. Buffer Management

Why it exists: Buffer management decides what happens when acquisition and readout rates differ.

Problem solved: Continuous capture cannot assume the host drains data at sample rate.

Responsibilities: Track filled pages, free pages, write/read ownership, dropped samples/pages, overflow, and flush behavior.

Receives: page-full events, host page-read completion, stream backpressure, continuous mode enable, and reset/abort.

Produces: page_ready, page_busy, overflow, dropped counters, current stall, max stall, and next write bank/page.

Guarantees: A page is never overwritten while still owned by readout unless the design explicitly drops/overwrites it and reports that loss.

Timing requirements: Buffer ownership decisions should happen at page boundaries or through registered flags, not through deep combinational muxes every sample.

Corner cases: Host starts reading just as page fills, both pages busy, flush during capture, reset during page ready, and page count not power-of-two.

Common mistakes: Silent overwrite, undercounting dropped samples, clearing page_ready before readout has latched metadata, and mixing sample counters with page-control timing.

Neighbor interactions: Sits between memory writer and streaming/readout. Reports errors/status to command processor.

Tradeoffs: Dropping pages is simple but lossy. Backpressuring acquisition preserves memory but misses real time. Larger cache buffers reduce drops but consume RAM. External DDR increases capacity but adds controller complexity.

Commercial practice: Deep acquisition memory plus high-bandwidth DMA. When streaming, commercial tools still expose overflow markers.

Fixed requirements: Loss policy must be explicit.

Implementation choices: Drop newest, drop oldest, pause capture, overwrite circularly, use cache FIFO, or use DDR-backed ring.

Assignment:

- Functional requirements: Define buffer ownership states and overflow policy.
- Acceptance criteria: Tests prove no silent loss; every dropped page/sample increments a counter or inserts a discontinuity marker.
- Edge cases to support: page fills while readout completes, all pages busy, host flush, and re-arm after overflow.
- Questions before RTL: Is the product goal continuous no-loss, best-effort streaming, or triggered snapshot?
- Review checklist: Page ownership is one-hot or otherwise provable; dropped counters saturate or wrap intentionally; flush cannot corrupt active write page.

## 9. Timestamping

Why it exists: Timestamping lets software reconstruct when samples occurred, especially with decimation, streaming gaps, or compressed data.

Problem solved: Raw samples alone cannot identify gaps, stalls, or variable-rate events.

Responsibilities: Count sample ticks, attach start time or deltas, mark discontinuities, and optionally record trigger timestamp.

Receives: sample_valid, accepted_sample, dropped-sample events, trigger_hit, reset/arm, and clock-rate configuration.

Produces: timestamp counter, capture start timestamp, trigger timestamp, packet timestamps, and discontinuity metadata.

Guarantees: Timestamp increments according to the sampling contract, not according to host readout speed.

Timing requirements: Wide timestamp counters should be isolated from RAM enable paths. Register timestamp data before packetization.

Corner cases: Counter wrap, reset/re-arm, dropped samples, decimation, and clock-rate changes.

Common mistakes: Timestamping readout time instead of capture time, failing to mark gaps, and using a wide timestamp compare in live capture control.

Neighbor interactions: Capture controller samples timestamps; streaming interface emits them; command/status exposes configuration.

Tradeoffs: Per-sample timestamps are expensive. Start time plus fixed sample period is cheap. Delta timestamps are useful for compressed event streams.

Commercial practice: Snapshot captures often use start/trigger time plus sample period; streaming/event analyzers use timestamped packets and gap markers.

Fixed requirements: Must state timestamp origin and wrap behavior.

Implementation choices: Global free-running counter, per-capture sample index, packet sequence number, or delta-time encoding.

Assignment:

- Functional requirements: Add enough metadata to distinguish continuous samples from gaps.
- Acceptance criteria: Software can reconstruct sample time for every returned sample or identify where reconstruction is impossible.
- Edge cases to support: timestamp wrap, dropped page, trigger at counter wrap, and decimated sample mode.
- Questions before RTL: Do you need absolute time, sample index, or only gap detection?
- Review checklist: Timestamp counter is not on critical RAM write path; gap markers are unambiguous; software contract is documented.

## 10. Compression

Why it exists: Compression reduces host bandwidth and memory usage when signals change slowly.

Problem solved: At high sample rates, raw streaming can exceed host link capacity.

Responsibilities: Detect repeated samples or transitions, encode runs/events, insert timestamps, and fall back when data is not compressible.

Receives: accepted samples, previous sample, timestamp/sample index, enable/config, and output backpressure.

Produces: compressed packets, raw fallback packets, run lengths, transition records, and overflow indicators.

Guarantees: Decompression reconstructs the original accepted sample sequence or explicitly marks loss.

Timing requirements: Compression should be after registered sampling and preferably not on the capture RAM write path unless heavily pipelined.

Corner cases: Run length overflow, every sample changes, first sample, disabled channels, packet FIFO full, and gap markers.

Common mistakes: Assuming compression always reduces bandwidth, losing the first sample of a run, and not bounding run counters.

Neighbor interactions: Uses sampler output or memory readout; feeds streaming interface and software decoder.

Tradeoffs: Run-length encoding is simple and good for idle signals. Transition-only encoding is compact but more complex. Protocol-aware compression is powerful but specialized.

Commercial practice: Many analyzers offer compression or transitional storage so memory depth expands when signals are quiet.

Fixed requirements: Decoder format must be lossless unless explicitly configured otherwise.

Implementation choices: No compression, RLE, transition packets, delta timestamps, or per-channel compression.

Assignment:

- Functional requirements: Define one compression format and an uncompressed fallback.
- Acceptance criteria: Randomized tests prove decompressed output matches raw samples.
- Edge cases to support: max run length, first/last sample, all samples change, no samples change, and discontinuity markers.
- Questions before RTL: Is compression applied before RAM, after RAM, or only to streaming output?
- Review checklist: Compression cannot stall capture silently; packet format has versioning; decoder tests exist.

## 11. Streaming Interface

Why it exists: Streaming moves data from FPGA to host without requiring software to read individual samples through slow commands.

Problem solved: Host links are packetized and backpressured; raw capture hardware is sample-clock driven.

Responsibilities: Packetize samples/status, manage FIFOs, handle backpressure, expose valid/ready or request/data protocol, and report stalls.

Receives: samples or memory read data, status packets, timestamps, errors, and host-ready indications.

Produces: framed response data, stream_valid, stream_data, request_data, FIFO writes, and stall counters.

Guarantees: Packet order is deterministic; backpressure either stalls a safe pipeline stage or reports loss.

Timing requirements: Packet formatting should be registered. Wide muxes into output FIFOs should not feed capture RAM control.

Corner cases: FIFO full, stream disabled mid-packet, abort/reset during packet, partial page, and status packet priority over data.

Common mistakes: Dropping status packets, interleaving packet types without framing, and allowing output FIFO full to block non-stoppable capture without accounting.

Neighbor interactions: Reads memory/readout pipeline, receives status/errors, and communicates with command processor/host link.

Tradeoffs: Larger FIFOs absorb bursts but use RAM. Fixed-size frames simplify host parsing. Variable-size packets improve efficiency.

Commercial practice: High-speed analyzers use DMA-like streaming with sequence numbers, timestamps, and overflow markers.

Fixed requirements: Packet framing and loss behavior must be specified.

Implementation choices: Command-response only, bulk streaming, AXI-stream-style valid/ready, fixed frames, or DMA descriptors.

Assignment:

- Functional requirements: Design a packet protocol for samples, status, errors, timestamps, and discontinuities.
- Acceptance criteria: Host parser can resynchronize after error or reset; FIFO full behavior is tested.
- Edge cases to support: partial packet reset, FIFO full, simultaneous status and sample packet, and page boundary.
- Questions before RTL: What is the minimum sustained host bandwidth? What metadata must every packet carry?
- Review checklist: Packet format is documented; stream cannot silently reorder data; stall counters are meaningful.

## 12. Command Processor

Why it exists: The command processor lets software configure and control the analyzer safely.

Problem solved: Host commands are asynchronous to capture intent and may arrive at unsafe times.

Responsibilities: Decode commands, validate arguments, update configuration registers, arm/abort/reset capture, initiate reads, and return responses.

Receives: host command frames, current status, capture state, readout state, and error flags.

Produces: configuration registers, command acknowledgments, error responses, and control strobes.

Guarantees: Invalid commands do not partially modify state. Commands that are illegal while active are rejected or deferred.

Timing requirements: Command decode should not be in the live sample/RAM path. Use registered configuration consumed by capture logic.

Corner cases: command during capture, command during readout, malformed length, unsupported mode, out-of-range counts, and repeated arm.

Common mistakes: Updating multi-register configuration while armed, accepting count values larger than memory without clamping/reporting, and using host command value directly in capture combinational logic.

Neighbor interactions: Configures capture controller, trigger engine, sampler, memory/readout, and streaming.

Tradeoffs: Strict command rejection is safer. Permissive live reconfiguration is more flexible but harder to verify.

Commercial practice: Configuration is usually staged, then committed on arm. Runtime commands are limited to stop, status, and marker operations.

Fixed requirements: Command atomicity and allowed states must be defined.

Implementation choices: Simple register map, framed commands, bus interface, shadow registers with commit, or command FIFO.

Assignment:

- Functional requirements: Implement a command map with validation and atomic configuration commit.
- Acceptance criteria: Invalid command tests prove no partial state changes.
- Edge cases to support: arm while busy, set count zero, set count too large, read before done, abort during stream.
- Questions before RTL: Which registers are writable while active? Are values clamped or rejected?
- Review checklist: Command decode is isolated from sample path; every command has ack/error; state-dependent legality is documented.

## 13. Error Handling

Why it exists: Error handling makes failures visible and recoverable.

Problem solved: Hardware can overflow, receive illegal commands, hit protocol errors, or lose samples.

Responsibilities: Detect errors, latch sticky status, count repeated events, report to host, and define recovery actions.

Receives: overflow, dropped pages, FIFO full, invalid commands, read underflow, memory conflicts, CDC faults, and reset/clear commands.

Produces: status flags, error codes, counters, warnings, and optional interrupt/stream markers.

Guarantees: Any data loss or protocol violation is observable by software.

Timing requirements: Error counters should be off the critical capture RAM path. Increment events may be registered or accumulated in slower domains.

Corner cases: Multiple errors same cycle, counter saturation, clear while error active, and reset during reporting.

Common mistakes: Only reporting the first error, clearing errors accidentally on status read, and using error logic to gate capture timing.

Neighbor interactions: Receives events from every subsystem and reports through command/streaming interface.

Tradeoffs: Sticky flags are simple. Detailed event logs are better for debug but consume memory and bandwidth.

Commercial practice: Instruments expose overflow, trigger timeout, buffer overrun, and transport errors explicitly.

Fixed requirements: Loss must never be silent.

Implementation choices: Sticky bits, saturating counters, event FIFO, debug registers, or stream markers.

Assignment:

- Functional requirements: Define error codes, sticky flags, counters, and clear behavior.
- Acceptance criteria: Every intentional data-loss scenario creates a host-visible marker or counter update.
- Edge cases to support: simultaneous errors, counter overflow, clear during active error, reset during report.
- Questions before RTL: Which errors are fatal? Which are warnings? Which require re-arm?
- Review checklist: Error paths do not lengthen RAM enable timing; software can diagnose capture quality.

## 14. Clock-Domain Crossings

Why it exists: CDC logic safely moves information between unrelated clocks.

Problem solved: Host link, sample clock, memory clock, DDR clock, and system clock may not be the same.

Responsibilities: Synchronize single-bit controls, transfer multi-bit values safely, cross FIFOs, reset synchronization, and document latency.

Receives: Signals from other clock domains and local clock/reset.

Produces: Locally synchronized pulses, stable multi-bit values, FIFO data, and CDC status.

Guarantees: No multi-bit bus is sampled incoherently unless encoded/handshaken.

Timing requirements: CDC paths require proper constraints, synchronizer attributes, and no false assumption of same-clock timing.

Corner cases: pulse shorter than destination clock, reset release skew, Gray-code pointer wrap, and simultaneous read/write FIFO edges.

Common mistakes: Double-flopping a bus, missing pulse synchronizers, unconstrained CDC paths, and using async reset release without synchronization.

Neighbor interactions: Connects host interface, command processor, sampler, DDR/cache, and stream output.

Tradeoffs: Async FIFOs are robust but use RAM. Handshakes are simple for low-rate controls. Gray counters are standard for FIFO pointers.

Commercial practice: CDC is treated as a first-class verification item with structural checks and synchronizer constraints.

Fixed requirements: Every crossing must have an explicit CDC method.

Implementation choices: Two-flop sync, toggle sync, pulse stretcher, handshake, async FIFO, dual-clock RAM, or Gray-coded pointers.

Assignment:

- Functional requirements: Create a CDC table listing source clock, destination clock, signal type, and crossing method.
- Acceptance criteria: No unsynchronized multi-bit crossing remains.
- Edge cases to support: reset release, fast-to-slow pulse, FIFO full/empty wrap, and clock halt.
- Questions before RTL: Which clocks are truly asynchronous? Which are derived but phase-unknown?
- Review checklist: CDC paths are constrained; synchronizers are marked; simulation tests include unrelated clock ratios.

## 15. Timing Closure Considerations

Why it exists: A design that is functionally correct but misses timing is not a working FPGA design.

Problem solved: Wide arithmetic, deep conditionals, high fanout, and long RAM routing can cut the achievable clock in half.

Responsibilities: Identify critical paths, pipeline control, register RAM controls, minimize fanout, reduce widths, and constrain clocks correctly.

Receives: RTL structure, synthesis reports, placement/timing reports, and target frequency.

Produces: Pipelined RTL, constraints, timing exceptions only when valid, and a timing review log.

Guarantees: Setup and hold pass for all real clocks and modes.

Timing requirements: At 100 MHz, the live sample-to-RAM write path must be roughly registered-control to RAM, not arithmetic-to-RAM.

Corner cases: Fanout from global control, reset fanout, generated clocks, unconstrained input clock, and RAM enable paths from counters.

Common mistakes: Relaxing clocks instead of fixing logic, adding false paths to real paths, using unsized constants, and letting status counters share capture control logic.

Neighbor interactions: Affects every subsystem, especially capture controller, trigger engine, and memory organization.

Tradeoffs: Pipelining improves Fmax but adds latency. Duplicating registers reduces fanout but uses area. Smaller buffers may improve placement but reduce capture depth.

Commercial practice: Acquisition paths are deeply registered, floorplanned when necessary, and separated from slow control paths.

Fixed requirements: Do not hide real setup failures with constraints.

Implementation choices: Pipeline stages, retiming, register duplication, memory banking, reduced widths, floorplanning, or lower fanout interfaces.

Assignment:

- Functional requirements: Produce a timing budget for sample input, trigger, RAM write, RAM read, and output packet paths.
- Acceptance criteria: Post-place timing meets target with margin, and critical paths match expected simple structures.
- Edge cases to support: max channel count, max memory depth, all features enabled, and worst-case command/status fanout.
- Questions before RTL: Which path is allowed one-cycle latency? Which path must be same-cycle exact?
- Review checklist: RAM enables are registered; wide compares are pipelined or off-path; report top paths after every major change.

## 16. Verification Strategy

Why it exists: Verification proves the analyzer behaves correctly across modes and corner cases.

Problem solved: Capture bugs are often off-by-one, rare races, or data-loss cases not visible in simple demos.

Responsibilities: Unit tests, integration tests, randomized tests, assertions, waveform inspection, hardware self-tests, and host-side validation.

Receives: RTL, test vectors, generated sample streams, command sequences, and expected software reconstruction.

Produces: pass/fail results, coverage, assertions, debug traces, and hardware validation reports.

Guarantees: Each subsystem contract is tested independently and in combination.

Timing requirements: Simulation does not replace timing analysis; hardware tests must include sample-rate stress.

Corner cases: wraparound, trigger boundary, reset/abort races, FIFO full, clock ratio variation, and max-depth captures.

Common mistakes: Testing only pretty counter waveforms, ignoring malformed commands, and not checking exact sample count/order.

Neighbor interactions: Verification should exercise all module boundaries and software reconstruction.

Tradeoffs: Directed tests are precise; randomized tests find unexpected interactions; formal assertions prove invariants but require clear properties.

Commercial practice: Acquisition engines are tested with deterministic pattern generators, protocol tests, long-duration stress, and manufacturing self-tests.

Fixed requirements: Exact sample sequence and metadata must be checkable.

Implementation choices: Verilog testbench, cocotb, formal, Python VCD checker, hardware loopback counter, or external pattern source.

Assignment:

- Functional requirements: Build tests for every mode, every terminal condition, and every buffer transition.
- Acceptance criteria: Tests fail on one-sample early/late bugs, dropped data, invalid trigger sample, and bad metadata.
- Edge cases to support: trigger at address 0, trigger at wrap, pre/post zero, max depth, reset/abort at every state.
- Questions before RTL: What invariants can be asserted every cycle? What should software verify after capture?
- Review checklist: Tests check values, not only waveforms; expected counts are exact; hardware reports include anomaly analysis.

## 17. Scaling To Multiple Channels

Why it exists: More channels increase width, routing, trigger complexity, memory bandwidth, and host bandwidth.

Problem solved: An analyzer must scale without turning every extra channel into a timing failure.

Responsibilities: Parameterize channel count, sample width, trigger masks, storage packing, streaming format, and disabled-channel behavior.

Receives: raw channel vector, enabled-channel mask, trigger masks/values, memory width constraints, and host format limits.

Produces: packed samples, channel metadata, trigger results, and stream packets.

Guarantees: Channel order and bit mapping are stable and documented.

Timing requirements: Wide reductions and muxes must be staged. Channel expansion should not create high-fanout unregistered buses.

Corner cases: disabled channels, non-power-of-two channel count, channel mapping mismatch, and simultaneous transitions.

Common mistakes: Hardcoding 8 channels, reversing bit order in software, using a wide equality comparator directly in a critical path, and failing to update packet width.

Neighbor interactions: Affects sampler, trigger engine, RAM width, compression, command register map, and host decoder.

Tradeoffs: Wider RAM stores samples naturally but may waste bits. Packing multiple narrow samples per word improves density but complicates write/read logic.

Commercial practice: Channel groups are often banked and independently configurable; high-end tools support threshold, pod, or probe-group metadata.

Fixed requirements: Bit order and channel mapping must be immutable for a given hardware build.

Implementation choices: Fixed width, parameterized width, grouped channels, packed storage, per-channel enable, or probe profiles.

Assignment:

- Functional requirements: Parameterize channel width and document host bit ordering.
- Acceptance criteria: Tests pass for at least 1, 8, and a non-default channel width if the design is parameterized.
- Edge cases to support: all channels disabled, one channel active, all channels toggling, and mask width mismatch.
- Questions before RTL: Is channel count compile-time fixed or runtime configurable?
- Review checklist: No hidden 8-bit assumptions; packet format carries width/version; trigger masks match channel width.

## 18. Professional Design Improvements

Why it exists: A robust instrument needs features beyond a minimal capture engine.

Problem solved: Real users need observability, calibration, reliability, and performance scaling.

Responsibilities: Add self-test, calibration hooks, external clocking, DDR buffering, advanced triggers, version registers, health counters, and software-visible diagnostics.

Receives: product requirements, board resources, host bandwidth, clock sources, DDR interface, and user workflows.

Produces: improved capture depth, better trigger modes, diagnostic reports, and maintainable hardware/software contracts.

Guarantees: Advanced features do not compromise basic acquisition correctness.

Timing requirements: New features must be separated from critical sample paths or pipelined from the start.

Corner cases: feature interaction, backwards-compatible command map, DDR refresh/stalls, external clock loss, and version mismatch.

Common mistakes: Adding features into the fast path, not versioning protocol changes, and failing to expose enough debug state.

Neighbor interactions: Enhancements often touch every subsystem; require stronger interface boundaries.

Tradeoffs: DDR gives depth but adds latency and CDC complexity. Advanced triggers increase value but add timing risk. Rich diagnostics consume bandwidth but shorten debug time.

Commercial practice: Instruments include acquisition memory hierarchy, calibrated input timing, sequenced triggers, protocol decoding, compression, and detailed health/status telemetry.

Fixed requirements: Basic capture correctness, status visibility, and protocol compatibility.

Implementation choices: DDR cache, multi-level trigger sequencer, input delay calibration, protocol decoders, embedded CPU control, or DMA engine.

Assignment:

- Functional requirements: Pick one professional improvement and write a design proposal before RTL.
- Acceptance criteria: Proposal includes interface changes, timing impact, verification plan, software changes, and rollback strategy.
- Edge cases to support: feature disabled, feature enabled under max load, reset/abort, and version mismatch.
- Questions before RTL: Does this feature belong in hardware, firmware, or host software? What does it do to timing closure?
- Review checklist: Feature is optional or backwards-compatible; fast path remains simple; diagnostics prove it works under stress.

## Final Review Challenge

Before writing RTL, answer these questions in writing:

- What is the exact definition of an accepted sample?
- Which clock owns each register?
- Does trigger detection use the same sample word that is written to memory?
- Is the trigger sample included in pre count, post count, both, or neither?
- What is the memory chronology rule after wraparound?
- Can host readout ever cause capture loss? If yes, how is loss reported?
- What is the worst live timing path by design, before synthesis?
- Which wide arithmetic operations are kept away from RAM enable/address/data?
- What does software need to reconstruct samples exactly?
- What assertion would catch your most likely off-by-one bug?
