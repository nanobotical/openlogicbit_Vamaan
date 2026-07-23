# 11 - New RAH App Checklist

Use this checklist when creating a new RAH app.

## Protocol

- [ ] Packet format documented.
- [ ] Command constants defined.
- [ ] Response constants defined.
- [ ] Error codes defined.
- [ ] Multi-packet readout length rule defined.
- [ ] Host and RTL constants match.

## RTL App

- [ ] App has `clk` and `rst`.
- [ ] Command input uses `data_queue_empty`, `data_frame`, and `request_data`.
- [ ] Response output uses `wr_fifo_full`, `resp_frame`, and `send_data`.
- [ ] `send_data` is one cycle wide.
- [ ] `resp_frame` is stable during `send_data`.
- [ ] No response is overwritten while pending.
- [ ] `CMD_RESET` clears all state.
- [ ] `CMD_ABORT` stops active operations.
- [ ] Unknown commands return error.

## Top Integration

- [ ] App macro added to `rah_var_defs.vh`.
- [ ] `TOTAL_APPS` updated.
- [ ] App connected to the correct `request_data[index]`.
- [ ] App reads from `GET_DATA_RAH(index)`.
- [ ] App writes to `SET_DATA_RAH(index)`.
- [ ] App drives `write_apps_data[index]`.
- [ ] No app id collision.
- [ ] New RTL file added to `effinity files/rah.xml`.

## Clocking

- [ ] App clock chosen intentionally.
- [ ] RAH decoder/encoder clocks left in known-good domains.
- [ ] Every clock-domain crossing is documented.
- [ ] Multi-bit crossings use FIFO or stable-payload handshake.
- [ ] Backpressure crosses safely.
- [ ] Reset exists in every active clock domain.

## Timing

- [ ] RAM enable/address/data are registered.
- [ ] Wide comparisons are not on RAM enable path.
- [ ] Status/debug counters are not in live capture timing path.
- [ ] Efinity setup timing reviewed.
- [ ] Hold timing reviewed.
- [ ] Failing paths are understood before hardware testing.

## Host Tool

- [ ] Can probe app info.
- [ ] Drains stale responses.
- [ ] Checks ACK command echo.
- [ ] Handles ERROR packets.
- [ ] Reports timeout context.
- [ ] Verifies actual returned sample count.
- [ ] Writes output with correct sample rate metadata.

## Verification

- [ ] App-only command test.
- [ ] App-only stream length test.
- [ ] CDC bridge test with different clocks.
- [ ] Top-level smoke test.
- [ ] Hardware app 0 probe.
- [ ] Hardware new app info/reset/status.
- [ ] Full capture/readout.
- [ ] Repeated stress loop.
- [ ] Timing report archived.

## Done Criteria

The app is ready to build on when:

- App 0 still works.
- Your app does not time out.
- Control commands ACK correctly.
- Streaming readout returns exactly the promised number of packets.
- Verification tool validates content.
- Timing report is either closed or the remaining overclock risk is explicitly accepted.

