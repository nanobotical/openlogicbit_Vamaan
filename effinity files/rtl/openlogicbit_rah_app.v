//-----------------------------------------------------------------
// Vaaman RAH OpenLogicBit-style 8-channel capture app
//-----------------------------------------------------------------
// RAH packets are 48 bits wide. Command packets use:
//   [47:40] command
//   [39:32] argument / reserved
//   [31: 0] value
//
// Response packets use:
//   0x80: ACK     [39:32] echoed command, [31:0] value
//   0x81: INFO    [39:32] channel count,   [31:0] max depth
//   0x82: STATUS  [39:32] flags,           [31:0] selected status counter
//   0x7f: ERROR   [39:32] echoed command,  [7:0] error code
//   0xa0: SAMPLE  [39:8]  sample index,    [7:0] sample bits
//   0xa2: PACKED  [39:32] sample count,    [31:0] up to four sample bytes
//   0xa3: PAGE    [39:32] page flags,      [31:0] page sample count
//-----------------------------------------------------------------
module openlogicbit_rah_app
#(
    parameter RAH_PACKET_WIDTH = 48,
    parameter NUM_CHANNELS     = 8,
    parameter SAMPLE_DEPTH     = 262144,
    parameter SAMPLE_DEPTH_W   = 18
)
(
    input                           clk,
    input                           rst,

    input                           data_queue_empty,
    input                           data_queue_almost_empty,
    input  [RAH_PACKET_WIDTH-1:0]   data_frame,
    output reg                      request_data,

    input                           wr_fifo_full,
    output reg [RAH_PACKET_WIDTH-1:0] resp_frame,
    output reg                      send_data,

    input  [NUM_CHANNELS-1:0]       sample_i
);

localparam CMD_INFO       = 8'h01;
localparam CMD_SET_DIV    = 8'h10;
localparam CMD_SET_COUNT  = 8'h11;
localparam CMD_SET_TRIGGER = 8'h12;
localparam CMD_SET_PRE    = 8'h13;
localparam CMD_SET_POST   = 8'h14;
localparam CMD_ARM        = 8'h20;
localparam CMD_ABORT      = 8'h21;
localparam CMD_RESET      = 8'h22;
localparam CMD_CONT_START = 8'h23;
localparam CMD_STOP       = 8'h24;
localparam CMD_PAUSE      = 8'h25;
localparam CMD_RESUME     = 8'h26;
localparam CMD_STATUS     = 8'h30;
localparam CMD_READ       = 8'h40;
localparam CMD_READ_START = 8'h41;
localparam CMD_READ_PAGE  = 8'h43;

localparam RESP_ACK       = 8'h80;
localparam RESP_INFO      = 8'h81;
localparam RESP_STATUS    = 8'h82;
localparam RESP_ERROR     = 8'h7f;
localparam RESP_SAMPLE    = 8'ha0;
localparam RESP_PACKED    = 8'ha2;
localparam RESP_PAGE      = 8'ha3;

localparam ERR_BAD_CMD    = 8'h01;
localparam ERR_BUSY       = 8'h02;
localparam ERR_NO_DATA    = 8'h03;

localparam PAGE_DEPTH     = SAMPLE_DEPTH / 2;
localparam PAGE_DEPTH_W   = SAMPLE_DEPTH_W - 1;

localparam CMD_IDLE        = 4'd0;
localparam CMD_WAIT0       = 4'd1;
localparam CMD_WAIT1       = 4'd2;
localparam CMD_POP         = 4'd3;
localparam CMD_EXEC        = 4'd4;
localparam CMD_READ_WAIT0  = 4'd5;
localparam CMD_READ_WAIT1  = 4'd6;
localparam CMD_READ_WAIT2  = 4'd7;
localparam CMD_READ_WAIT3  = 4'd8;
localparam CMD_STATUS_SEND = 4'd9;
localparam CMD_ARM_START   = 4'd10;
localparam CMD_CONT_RUN    = 4'd11;

reg [3:0] cmd_state_q;
reg [RAH_PACKET_WIDTH-1:0] cmd_q;

reg [31:0] sample_div_q;
reg [31:0] div_count_q;
reg sample_every_clock_q;
reg sample_tick_q;
reg [SAMPLE_DEPTH_W:0] requested_target_q;
reg [SAMPLE_DEPTH_W:0] target_last_q;
reg [SAMPLE_DEPTH_W:0] capture_count_q;
reg [SAMPLE_DEPTH_W:0] read_remaining_q;
reg [SAMPLE_DEPTH_W:0] readout_remaining_q;
reg [SAMPLE_DEPTH_W-1:0] write_ptr_q;
reg [SAMPLE_DEPTH_W-1:0] read_ptr_q;
reg [31:0] read_index_q;

reg capture_active_q;
reg capture_done_q;
reg overflow_q;
reg readout_active_q;
reg readout_prefetch_valid_q;
reg readout_ram_valid_q;
reg readout_data_valid_q;
reg readout_sample_valid_q;

reg [RAH_PACKET_WIDTH-1:0] ctrl_frame_q;
reg ctrl_valid_q;
reg [RAH_PACKET_WIDTH-1:0] stream_frame_q;
reg stream_valid_q;
reg [7:0] status_flags_q;
reg [31:0] status_value_q;

reg [31:0] command_count_q;
reg [31:0] ctrl_sent_count_q;
reg [31:0] sample_sent_count_q;
reg [31:0] response_drop_count_q;
reg [31:0] output_stall_count_q;
reg [31:0] completed_page_count_q;
reg [31:0] streamed_page_count_q;
reg [31:0] dropped_page_count_q;
reg [31:0] dropped_sample_count_q;
reg [31:0] current_stall_samples_q;
reg [31:0] max_stall_samples_q;
reg [31:0] stall_max_candidate_q;
reg        stall_max_update_q;

reg continuous_mode_q;
reg capture_paused_q;
reg page_wait_q;
reg write_page_q;
reg [PAGE_DEPTH_W-1:0] page_write_offset_q;
reg [1:0] page_ready_q;
reg [31:0] page0_sample_count_q;
reg [31:0] page1_sample_count_q;
reg [31:0] page0_start_index_q;
reg [31:0] page1_start_index_q;
reg [31:0] continuous_sample_index_q;

reg packed_readout_active_q;
reg packed_send_pending_q;
reg packed_prefetch_valid_q;
reg packed_ram_valid_q;
reg packed_data_valid_q;
reg packed_sample_valid_q;
reg packed_page_q;
reg [PAGE_DEPTH_W-1:0] packed_read_offset_q;
reg [31:0] packed_remaining_q;
reg [2:0] packed_fill_count_q;
reg [31:0] packed_payload_q;

reg memory_read_page_q;
reg [PAGE_DEPTH_W-1:0] memory_read_offset_q;
wire [NUM_CHANNELS-1:0] memory_read_sample_w;
reg [NUM_CHANNELS-1:0] sample_stage_q;
reg ram_write_req_q;
reg ram_write_page_q;
reg [PAGE_DEPTH_W-1:0] ram_write_offset_q;
reg [NUM_CHANNELS-1:0] ram_write_sample_q;
reg ram_read_req_q;

wire [7:0]  cmd_w     = cmd_q[47:40];
wire [7:0]  arg_w     = cmd_q[39:32];
wire [31:0] value_w   = cmd_q[31:0];
wire [31:0] depth_w   = SAMPLE_DEPTH[31:0];
wire [SAMPLE_DEPTH_W:0] requested_value_target_w =
    (value_w == 32'd0 || value_w > depth_w) ? SAMPLE_DEPTH[SAMPLE_DEPTH_W:0] :
                                               value_w[SAMPLE_DEPTH_W:0];
wire [SAMPLE_DEPTH_W:0] requested_value_last_w =
    requested_value_target_w - {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
wire [SAMPLE_DEPTH_W:0] target_count_w = requested_target_q;
wire [31:0] target_32_w = {{(32-SAMPLE_DEPTH_W-1){1'b0}}, requested_target_q};
wire [31:0] current_stall_next_w = current_stall_samples_q + 32'd1;
wire [31:0] capture_count_32_w = {{(32-SAMPLE_DEPTH_W-1){1'b0}}, capture_count_q};
wire [31:0] read_remaining_32_w = {{(32-SAMPLE_DEPTH_W-1){1'b0}}, read_remaining_q};
wire [31:0] readout_target_32_w = (value_w == 32'd0 || value_w > read_remaining_32_w) ?
                                   read_remaining_32_w : value_w;
wire [SAMPLE_DEPTH_W:0] readout_target_w = readout_target_32_w[SAMPLE_DEPTH_W:0];
wire [SAMPLE_DEPTH_W-1:0] read_ptr_next_w =
    read_ptr_q + {{(SAMPLE_DEPTH_W-1){1'b0}}, 1'b1};
wire ctrl_drain_w = ctrl_valid_q && !wr_fifo_full;
wire ctrl_ready_w = !ctrl_valid_q || ctrl_drain_w;
wire stream_drain_w = !ctrl_valid_q && stream_valid_q && !wr_fifo_full;
wire stream_ready_w = !stream_valid_q;
wire cmd_reset_abort_w = (cmd_w == CMD_RESET) || (cmd_w == CMD_ABORT);
wire cmd_exec_ready_w = cmd_reset_abort_w || ctrl_ready_w;
wire cmd_blocks_stream_w = (cmd_state_q == CMD_EXEC) && cmd_exec_ready_w &&
                           (cmd_reset_abort_w ||
                            (cmd_w == CMD_ARM && !capture_active_q) ||
                            (cmd_w == CMD_READ) ||
                            (cmd_w == CMD_READ_PAGE));
wire [7:0] status_flags_w = {data_queue_empty, wr_fifo_full, stream_valid_q, ctrl_valid_q,
                             (readout_active_q || packed_readout_active_q), overflow_q,
                             capture_done_q, capture_active_q};
wire [1:0] page_ready_count_w = {1'b0, page_ready_q[0]} + {1'b0, page_ready_q[1]};
wire [31:0] page_depth_w = PAGE_DEPTH[31:0];
wire [31:0] active_page_count_w = write_page_q ? page1_sample_count_q : page0_sample_count_q;
wire read_page_select_w = page_ready_q[0] ? 1'b0 : 1'b1;
wire [31:0] read_page_count_w = page_ready_q[0] ? page0_sample_count_q : page1_sample_count_q;
wire next_write_page_w = ~write_page_q;
wire next_write_page_busy_w = page_ready_q[next_write_page_w] ||
                              (packed_readout_active_q && packed_page_q == next_write_page_w);
wire [PAGE_DEPTH_W-1:0] packed_next_offset_w =
    packed_read_offset_q + {{(PAGE_DEPTH_W-1){1'b0}}, 1'b1};
wire capture_write_valid_w = capture_active_q && sample_tick_q &&
                             (!continuous_mode_q || (!capture_paused_q && !page_wait_q));
wire capture_write_page_w = continuous_mode_q ? write_page_q : write_ptr_q[SAMPLE_DEPTH_W-1];
wire [PAGE_DEPTH_W-1:0] capture_write_offset_w =
    continuous_mode_q ? page_write_offset_q : write_ptr_q[PAGE_DEPTH_W-1:0];
wire packed_can_fetch_w = packed_readout_active_q && !packed_send_pending_q &&
                          packed_remaining_q != 32'd0;

function [31:0] status_value;
    input [7:0] selector;
begin
    case (selector)
    8'd1:    status_value = read_remaining_32_w;
    8'd2:    status_value = command_count_q;
    8'd3:    status_value = ctrl_sent_count_q;
    8'd4:    status_value = sample_sent_count_q;
    8'd5:    status_value = response_drop_count_q;
    8'd6:    status_value = output_stall_count_q;
    8'd7:    status_value = {30'b0, page_ready_count_w};
    8'd8:    status_value = completed_page_count_q;
    8'd9:    status_value = streamed_page_count_q;
    8'd10:   status_value = dropped_page_count_q;
    8'd11:   status_value = continuous_sample_index_q;
    8'd12:   status_value = active_page_count_w;
    8'd13:   status_value = {31'b0, page_wait_q};
    8'd14:   status_value = dropped_sample_count_q;
    8'd15:   status_value = max_stall_samples_q;
    8'd16:   status_value = current_stall_samples_q;
    default: status_value = capture_count_32_w;
    endcase
end
endfunction

task queue_control_response;
    input [RAH_PACKET_WIDTH-1:0] frame;
begin
    ctrl_frame_q <= frame;
    ctrl_valid_q <= 1'b1;
end
endtask

task reset_app_state;
begin
    capture_active_q    <= 1'b0;
    capture_done_q      <= 1'b0;
    overflow_q          <= 1'b0;
    readout_active_q    <= 1'b0;
    readout_prefetch_valid_q <= 1'b0;
    readout_ram_valid_q      <= 1'b0;
    readout_data_valid_q     <= 1'b0;
    readout_sample_valid_q   <= 1'b0;
    div_count_q         <= 32'd0;
    sample_tick_q       <= 1'b0;
    capture_count_q     <= {(SAMPLE_DEPTH_W+1){1'b0}};
    read_remaining_q    <= {(SAMPLE_DEPTH_W+1){1'b0}};
    readout_remaining_q <= {(SAMPLE_DEPTH_W+1){1'b0}};
    write_ptr_q         <= {SAMPLE_DEPTH_W{1'b0}};
    read_ptr_q          <= {SAMPLE_DEPTH_W{1'b0}};
    read_index_q        <= 32'd0;
    stream_frame_q      <= {RAH_PACKET_WIDTH{1'b0}};
    stream_valid_q      <= 1'b0;
    completed_page_count_q <= 32'd0;
    streamed_page_count_q  <= 32'd0;
    dropped_page_count_q   <= 32'd0;
    dropped_sample_count_q <= 32'd0;
    current_stall_samples_q <= 32'd0;
    max_stall_samples_q    <= 32'd0;
    stall_max_candidate_q   <= 32'd0;
    stall_max_update_q      <= 1'b0;
    continuous_mode_q      <= 1'b0;
    capture_paused_q       <= 1'b0;
    page_wait_q            <= 1'b0;
    write_page_q           <= 1'b0;
    page_write_offset_q    <= {PAGE_DEPTH_W{1'b0}};
    page_ready_q           <= 2'b00;
    page0_sample_count_q   <= 32'd0;
    page1_sample_count_q   <= 32'd0;
    page0_start_index_q    <= 32'd0;
    page1_start_index_q    <= 32'd0;
    continuous_sample_index_q <= 32'd0;
    packed_readout_active_q <= 1'b0;
    packed_send_pending_q   <= 1'b0;
    packed_prefetch_valid_q <= 1'b0;
    packed_ram_valid_q      <= 1'b0;
    packed_data_valid_q     <= 1'b0;
    packed_sample_valid_q   <= 1'b0;
    packed_page_q           <= 1'b0;
    packed_read_offset_q    <= {PAGE_DEPTH_W{1'b0}};
    packed_remaining_q      <= 32'd0;
    packed_fill_count_q     <= 3'd0;
    packed_payload_q        <= 32'd0;
    memory_read_page_q      <= 1'b0;
    memory_read_offset_q    <= {PAGE_DEPTH_W{1'b0}};
    sample_stage_q          <= {NUM_CHANNELS{1'b0}};
    ram_write_req_q         <= 1'b0;
    ram_write_page_q        <= 1'b0;
    ram_write_offset_q      <= {PAGE_DEPTH_W{1'b0}};
    ram_write_sample_q      <= {NUM_CHANNELS{1'b0}};
    ram_read_req_q          <= 1'b0;
end
endtask

openlogicbit_sample_ram
#(
    .NUM_CHANNELS(NUM_CHANNELS),
    .PAGE_DEPTH(PAGE_DEPTH),
    .PAGE_DEPTH_W(PAGE_DEPTH_W)
)
u_sample_ram
(
    .clk(clk),
    .rst(rst),
    .write_req_i(ram_write_req_q),
    .write_page_i(ram_write_page_q),
    .write_offset_i(ram_write_offset_q),
    .write_sample_i(ram_write_sample_q),
    .read_req_i(ram_read_req_q),
    .read_page_i(memory_read_page_q),
    .read_offset_i(memory_read_offset_q),
    .read_sample_o(memory_read_sample_w)
);

always @(posedge clk)
begin
    if (rst)
    begin
        send_data           <= 1'b0;
        resp_frame          <= {RAH_PACKET_WIDTH{1'b0}};
        ctrl_frame_q        <= {RAH_PACKET_WIDTH{1'b0}};
        ctrl_valid_q        <= 1'b0;
        status_flags_q      <= 8'd0;
        status_value_q      <= 32'd0;
        request_data        <= 1'b0;
        cmd_state_q         <= CMD_IDLE;
        cmd_q               <= {RAH_PACKET_WIDTH{1'b0}};
        sample_div_q        <= 32'd0;
        sample_every_clock_q <= 1'b1;
        sample_tick_q       <= 1'b0;
        requested_target_q  <= SAMPLE_DEPTH[SAMPLE_DEPTH_W:0];
        target_last_q       <= SAMPLE_DEPTH[SAMPLE_DEPTH_W:0] - {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
        command_count_q     <= 32'd0;
        ctrl_sent_count_q   <= 32'd0;
        sample_sent_count_q <= 32'd0;
        response_drop_count_q <= 32'd0;
        output_stall_count_q  <= 32'd0;
        reset_app_state();
    end
    else
    begin
        send_data    <= 1'b0;
        request_data <= 1'b0;
        ram_write_req_q <= 1'b0;
        ram_read_req_q  <= 1'b0;
        sample_stage_q <= sample_i;
        if (stall_max_update_q)
            max_stall_samples_q <= stall_max_candidate_q;
        stall_max_update_q <= 1'b0;

        if ((ctrl_valid_q || stream_valid_q) && wr_fifo_full)
            output_stall_count_q <= output_stall_count_q + 32'd1;

        if (readout_prefetch_valid_q)
        begin
            readout_prefetch_valid_q <= 1'b0;
            readout_ram_valid_q      <= 1'b1;
        end

        if (readout_ram_valid_q)
        begin
            readout_ram_valid_q      <= 1'b0;
            readout_data_valid_q     <= 1'b1;
        end

        if (readout_data_valid_q)
        begin
            readout_data_valid_q     <= 1'b0;
            readout_sample_valid_q   <= 1'b1;
        end

        if (packed_prefetch_valid_q)
        begin
            packed_prefetch_valid_q <= 1'b0;
            packed_ram_valid_q      <= 1'b1;
        end

        if (packed_ram_valid_q)
        begin
            packed_ram_valid_q      <= 1'b0;
            packed_data_valid_q     <= 1'b1;
        end

        if (packed_data_valid_q)
        begin
            packed_data_valid_q     <= 1'b0;
            packed_sample_valid_q   <= 1'b1;
        end

        if (!wr_fifo_full)
        begin
            if (ctrl_valid_q)
            begin
                resp_frame        <= ctrl_frame_q;
                send_data         <= 1'b1;
                ctrl_valid_q      <= 1'b0;
                ctrl_sent_count_q <= ctrl_sent_count_q + 32'd1;
            end
            else if (stream_valid_q)
            begin
                resp_frame          <= stream_frame_q;
                send_data           <= 1'b1;
                stream_valid_q      <= 1'b0;
                sample_sent_count_q <= sample_sent_count_q + 32'd1;
            end
        end

        if (continuous_mode_q && page_wait_q && !next_write_page_busy_w)
        begin
            write_page_q        <= next_write_page_w;
            page_write_offset_q <= {PAGE_DEPTH_W{1'b0}};
            page_wait_q         <= 1'b0;
            if (next_write_page_w)
            begin
                page1_sample_count_q <= 32'd0;
                page1_start_index_q  <= continuous_sample_index_q;
            end
            else
            begin
                page0_sample_count_q <= 32'd0;
                page0_start_index_q  <= continuous_sample_index_q;
            end
        end

        if (capture_write_valid_w)
        begin
            ram_write_req_q    <= 1'b1;
            ram_write_page_q   <= capture_write_page_w;
            ram_write_offset_q <= capture_write_offset_w;
            ram_write_sample_q <= sample_stage_q;
        end

        // Capture engine: independent from command polling and readout.
        sample_tick_q <= 1'b0;
        if (capture_active_q)
        begin
            if (sample_every_clock_q)
                sample_tick_q <= 1'b1;
            else if (div_count_q == 32'd0)
            begin
                div_count_q   <= sample_div_q;
                sample_tick_q <= 1'b1;
            end
            else
                div_count_q <= div_count_q - 32'd1;

            if (sample_tick_q)
            begin
                if (continuous_mode_q)
                begin
                    if (!capture_paused_q && !page_wait_q)
                    begin
                        current_stall_samples_q <= 32'd0;
                        continuous_sample_index_q <= continuous_sample_index_q + 32'd1;
                        capture_count_q <= capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
                        if (write_page_q)
                            page1_sample_count_q <= page1_sample_count_q + 32'd1;
                        else
                            page0_sample_count_q <= page0_sample_count_q + 32'd1;

                        if (page_write_offset_q == {PAGE_DEPTH_W{1'b1}})
                        begin
                            completed_page_count_q <= completed_page_count_q + 32'd1;
                            if (write_page_q)
                                page_ready_q[1] <= 1'b1;
                            else
                                page_ready_q[0] <= 1'b1;

                            if (next_write_page_busy_w)
                            begin
                                overflow_q <= 1'b1;
                                dropped_page_count_q <= dropped_page_count_q + 32'd1;
                                page_wait_q <= 1'b1;
                            end
                            else
                            begin
                                write_page_q        <= next_write_page_w;
                                page_write_offset_q <= {PAGE_DEPTH_W{1'b0}};
                                if (write_page_q)
                                begin
                                    page0_sample_count_q   <= 32'd0;
                                    page0_start_index_q    <= continuous_sample_index_q + 32'd1;
                                end
                                else
                                begin
                                    page1_sample_count_q   <= 32'd0;
                                    page1_start_index_q    <= continuous_sample_index_q + 32'd1;
                                end
                            end
                        end
                        else
                            page_write_offset_q <= page_write_offset_q + {{(PAGE_DEPTH_W-1){1'b0}}, 1'b1};
                    end
                    else
                    begin
                        dropped_sample_count_q  <= dropped_sample_count_q + 32'd1;
                        current_stall_samples_q <= current_stall_next_w;
                        stall_max_candidate_q   <= current_stall_next_w;
                        stall_max_update_q      <= (current_stall_next_w > max_stall_samples_q);
                    end
                end
                else
                begin
                    write_ptr_q             <= write_ptr_q + {{(SAMPLE_DEPTH_W-1){1'b0}}, 1'b1};
                    capture_count_q         <= capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};

                    if (capture_count_q == target_last_q)
                    begin
                        capture_active_q <= 1'b0;
                        capture_done_q   <= 1'b1;
                        read_remaining_q <= target_count_w;
                    end
                end
            end
        end

        // Command/control FSM: command intake is not blocked by readout_active_q.
        case (cmd_state_q)
        CMD_IDLE:
        begin
            if (!data_queue_empty)
            begin
                request_data <= 1'b1;
                cmd_state_q  <= CMD_WAIT0;
            end
        end

        CMD_WAIT0:
            cmd_state_q <= CMD_WAIT1;

        CMD_WAIT1:
            cmd_state_q <= CMD_POP;

        CMD_POP:
        begin
            cmd_q       <= data_frame;
            cmd_state_q <= CMD_EXEC;
        end

        CMD_READ_WAIT0:
            cmd_state_q <= CMD_READ_WAIT1;

        CMD_READ_WAIT1:
            cmd_state_q <= CMD_READ_WAIT2;

        CMD_READ_WAIT2:
            cmd_state_q <= CMD_READ_WAIT3;

        CMD_READ_WAIT3:
        begin
            if (ctrl_ready_w)
            begin
                queue_control_response({RESP_SAMPLE, read_index_q, memory_read_sample_w});
                read_ptr_q       <= read_ptr_next_w;
                read_index_q     <= read_index_q + 32'd1;
                read_remaining_q <= read_remaining_q - {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
                cmd_state_q      <= CMD_IDLE;
            end
        end

        CMD_STATUS_SEND:
        begin
            if (ctrl_ready_w)
            begin
                queue_control_response({RESP_STATUS, status_flags_q, status_value_q});
                cmd_state_q <= CMD_IDLE;
            end
        end

        CMD_ARM_START:
        begin
            if (ctrl_ready_w)
            begin
                reset_app_state();
                capture_active_q <= 1'b1;
                queue_control_response({RESP_ACK, CMD_ARM, target_32_w});
                cmd_state_q <= CMD_IDLE;
            end
        end

        CMD_CONT_RUN:
        begin
            if (ctrl_ready_w)
            begin
                reset_app_state();
                continuous_mode_q      <= 1'b1;
                capture_active_q       <= 1'b1;
                capture_paused_q       <= 1'b0;
                page_wait_q            <= 1'b0;
                write_page_q           <= 1'b0;
                page_write_offset_q    <= {PAGE_DEPTH_W{1'b0}};
                page0_start_index_q    <= 32'd0;
                page0_sample_count_q   <= 32'd0;
                queue_control_response({RESP_ACK, CMD_CONT_START, page_depth_w});
                cmd_state_q <= CMD_IDLE;
            end
        end

        CMD_EXEC:
        begin
            if (cmd_exec_ready_w)
            begin
                command_count_q <= command_count_q + 32'd1;

                case (cmd_w)
                CMD_INFO:
                    queue_control_response({RESP_INFO, NUM_CHANNELS[7:0], depth_w});

                CMD_SET_DIV:
                begin
                    sample_div_q         <= value_w;
                    sample_every_clock_q <= (value_w == 32'd0);
                    queue_control_response({RESP_ACK, CMD_SET_DIV, value_w});
                end

                CMD_SET_COUNT:
                begin
                    requested_target_q <= requested_value_target_w;
                    target_last_q      <= requested_value_last_w;
                    queue_control_response({RESP_ACK, CMD_SET_COUNT, value_w});
                end

                CMD_SET_TRIGGER:
                    queue_control_response({RESP_ERROR, CMD_SET_TRIGGER, 24'b0, ERR_BAD_CMD});

                CMD_SET_PRE:
                    queue_control_response({RESP_ERROR, CMD_SET_PRE, 24'b0, ERR_BAD_CMD});

                CMD_SET_POST:
                    queue_control_response({RESP_ERROR, CMD_SET_POST, 24'b0, ERR_BAD_CMD});

                CMD_ARM:
                begin
                    if (capture_active_q)
                        queue_control_response({RESP_ERROR, CMD_ARM, 24'b0, ERR_BUSY});
                    else
                        cmd_state_q <= CMD_ARM_START;
                end

                CMD_ABORT:
                begin
                    if (ctrl_valid_q && !ctrl_drain_w)
                        response_drop_count_q <= response_drop_count_q + 32'd1;
                    capture_active_q    <= 1'b0;
                    capture_done_q      <= 1'b0;
                    continuous_mode_q   <= 1'b0;
                    capture_paused_q    <= 1'b0;
                    page_wait_q         <= 1'b0;
                    readout_active_q    <= 1'b0;
                    readout_prefetch_valid_q <= 1'b0;
                    readout_ram_valid_q      <= 1'b0;
                    readout_data_valid_q     <= 1'b0;
                    readout_sample_valid_q   <= 1'b0;
                    readout_remaining_q <= {(SAMPLE_DEPTH_W+1){1'b0}};
                    packed_readout_active_q <= 1'b0;
                    packed_send_pending_q   <= 1'b0;
                    packed_prefetch_valid_q <= 1'b0;
                    packed_ram_valid_q      <= 1'b0;
                    packed_data_valid_q     <= 1'b0;
                    packed_sample_valid_q   <= 1'b0;
                    stream_frame_q      <= {RAH_PACKET_WIDTH{1'b0}};
                    stream_valid_q      <= 1'b0;
                    queue_control_response({RESP_ACK, CMD_ABORT, 32'd0});
                end

                CMD_RESET:
                begin
                    if (ctrl_valid_q && !ctrl_drain_w)
                        response_drop_count_q <= response_drop_count_q + 32'd1;
                    reset_app_state();
                    queue_control_response({RESP_ACK, CMD_RESET, 32'd0});
                end

                CMD_CONT_START:
                begin
                    if (capture_active_q || readout_active_q || packed_readout_active_q)
                        queue_control_response({RESP_ERROR, CMD_CONT_START, 24'b0, ERR_BUSY});
                    else
                        cmd_state_q <= CMD_CONT_RUN;
                end

                CMD_STOP:
                begin
                    capture_active_q  <= 1'b0;
                    continuous_mode_q <= 1'b0;
                    capture_paused_q  <= 1'b0;
                    page_wait_q       <= 1'b0;
                    capture_done_q    <= 1'b1;
                    if (page_write_offset_q != {PAGE_DEPTH_W{1'b0}})
                    begin
                        completed_page_count_q <= completed_page_count_q + 32'd1;
                        if (write_page_q)
                        begin
                            page_ready_q[1]      <= 1'b1;
                            page1_sample_count_q <= {{(32-PAGE_DEPTH_W){1'b0}}, page_write_offset_q};
                        end
                        else
                        begin
                            page_ready_q[0]      <= 1'b1;
                            page0_sample_count_q <= {{(32-PAGE_DEPTH_W){1'b0}}, page_write_offset_q};
                        end
                    end
                    queue_control_response({RESP_ACK, CMD_STOP, {30'b0, page_ready_count_w}});
                end

                CMD_PAUSE:
                begin
                    if (!continuous_mode_q)
                        queue_control_response({RESP_ERROR, CMD_PAUSE, 24'b0, ERR_NO_DATA});
                    else
                    begin
                        capture_paused_q <= 1'b1;
                        queue_control_response({RESP_ACK, CMD_PAUSE, continuous_sample_index_q});
                    end
                end

                CMD_RESUME:
                begin
                    if (!continuous_mode_q)
                        queue_control_response({RESP_ERROR, CMD_RESUME, 24'b0, ERR_NO_DATA});
                    else
                    begin
                        capture_paused_q <= 1'b0;
                        queue_control_response({RESP_ACK, CMD_RESUME, continuous_sample_index_q});
                    end
                end

                CMD_STATUS:
                begin
                    status_flags_q <= status_flags_w;
                    status_value_q <= status_value(arg_w);
                    cmd_state_q    <= CMD_STATUS_SEND;
                end

                CMD_READ:
                begin
                    if (!capture_done_q || read_remaining_q == {(SAMPLE_DEPTH_W+1){1'b0}})
                        queue_control_response({RESP_ERROR, CMD_READ, 24'b0, ERR_NO_DATA});
                    else
                    begin
                        memory_read_page_q   <= read_ptr_q[SAMPLE_DEPTH_W-1];
                        memory_read_offset_q <= read_ptr_q[PAGE_DEPTH_W-1:0];
                        ram_read_req_q       <= 1'b1;
                        cmd_state_q          <= CMD_READ_WAIT0;
                    end
                end

                CMD_READ_START:
                begin
                    if (!capture_done_q || read_remaining_q == {(SAMPLE_DEPTH_W+1){1'b0}})
                        queue_control_response({RESP_ERROR, CMD_READ_START, 24'b0, ERR_NO_DATA});
                    else
                    begin
                        readout_active_q    <= 1'b1;
                        readout_prefetch_valid_q <= 1'b0;
                        readout_ram_valid_q      <= 1'b0;
                        readout_data_valid_q     <= 1'b0;
                        readout_sample_valid_q   <= 1'b0;
                        readout_remaining_q <= readout_target_w;
                        queue_control_response({RESP_ACK, CMD_READ_START, readout_target_32_w});
                    end
                end

                CMD_READ_PAGE:
                begin
                    if (readout_active_q || packed_readout_active_q)
                        queue_control_response({RESP_ERROR, CMD_READ_PAGE, 24'b0, ERR_BUSY});
                    else if (page_ready_q == 2'b00)
                        queue_control_response({RESP_ERROR, CMD_READ_PAGE, 24'b0, ERR_NO_DATA});
                    else
                    begin
                        packed_readout_active_q <= 1'b1;
                        packed_send_pending_q   <= 1'b0;
                        packed_prefetch_valid_q <= 1'b0;
                        packed_ram_valid_q      <= 1'b0;
                        packed_data_valid_q     <= 1'b0;
                        packed_sample_valid_q   <= 1'b0;
                        packed_page_q           <= read_page_select_w;
                        packed_read_offset_q    <= {PAGE_DEPTH_W{1'b0}};
                        packed_remaining_q      <= read_page_count_w;
                        packed_fill_count_q     <= 3'd0;
                        packed_payload_q        <= 32'd0;
                        if (read_page_select_w)
                            page_ready_q[1] <= 1'b0;
                        else
                            page_ready_q[0] <= 1'b0;
                        queue_control_response({RESP_PAGE, {7'b0, read_page_select_w}, read_page_count_w});
                    end
                end

                default:
                    queue_control_response({RESP_ERROR, cmd_w, 24'b0, ERR_BAD_CMD});
                endcase

                if (cmd_w != CMD_READ && cmd_w != CMD_STATUS &&
                    cmd_w != CMD_ARM && cmd_w != CMD_CONT_START)
                    cmd_state_q <= CMD_IDLE;
            end
        end

        default:
            cmd_state_q <= CMD_IDLE;
        endcase

        // Readout engine: valid/ready style producer into the RAH encoder FIFO.
        // New command responses have priority over streaming sample packets.
        if (readout_active_q)
        begin
            if (!readout_prefetch_valid_q && !readout_sample_valid_q &&
                !readout_ram_valid_q && !readout_data_valid_q &&
                readout_remaining_q != {(SAMPLE_DEPTH_W+1){1'b0}})

            begin
                memory_read_page_q      <= read_ptr_q[SAMPLE_DEPTH_W-1];
                memory_read_offset_q    <= read_ptr_q[PAGE_DEPTH_W-1:0];
                ram_read_req_q          <= 1'b1;
                readout_prefetch_valid_q <= 1'b1;
            end
            else if (readout_sample_valid_q && stream_ready_w && !cmd_blocks_stream_w)
            begin
                stream_frame_q       <= {RESP_SAMPLE, read_index_q, memory_read_sample_w};
                stream_valid_q       <= 1'b1;
                read_ptr_q           <= read_ptr_next_w;
                read_index_q         <= read_index_q + 32'd1;
                read_remaining_q     <= read_remaining_q - {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
                readout_remaining_q  <= readout_remaining_q - {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
                readout_sample_valid_q <= 1'b0;

                if (read_remaining_q == {{SAMPLE_DEPTH_W{1'b0}}, 1'b1} ||
                    readout_remaining_q == {{SAMPLE_DEPTH_W{1'b0}}, 1'b1})
                    readout_active_q <= 1'b0;
            end
        end

        // Packed page readout: one RAM byte per clock, up to four samples per RAH packet.
        if (packed_readout_active_q)
        begin
            if (packed_send_pending_q)
            begin
                if (stream_ready_w && !cmd_blocks_stream_w)
                begin
                    stream_frame_q        <= {RESP_PACKED, {5'b0, packed_fill_count_q}, packed_payload_q};
                    stream_valid_q        <= 1'b1;
                    packed_send_pending_q <= 1'b0;
                    packed_fill_count_q   <= 3'd0;
                    packed_payload_q      <= 32'd0;
                    packed_prefetch_valid_q <= 1'b0;
                    packed_ram_valid_q      <= 1'b0;
                    packed_data_valid_q     <= 1'b0;
                    packed_sample_valid_q   <= 1'b0;
                    if (packed_remaining_q == 32'd0)
                    begin
                        packed_readout_active_q <= 1'b0;
                        streamed_page_count_q   <= streamed_page_count_q + 32'd1;
                        memory_read_page_q      <= read_ptr_q[SAMPLE_DEPTH_W-1];
                        memory_read_offset_q    <= read_ptr_q[PAGE_DEPTH_W-1:0];
                        ram_read_req_q          <= 1'b1;
                    end
                end
            end
            else if (packed_can_fetch_w)
            begin
                if (!packed_prefetch_valid_q && !packed_ram_valid_q &&
                    !packed_data_valid_q && !packed_sample_valid_q)
                begin
                    memory_read_page_q      <= packed_page_q;
                    memory_read_offset_q    <= packed_read_offset_q;
                    ram_read_req_q          <= 1'b1;
                    packed_prefetch_valid_q <= 1'b1;
                end
                else if (packed_sample_valid_q)
                begin
                    case (packed_fill_count_q)
                    3'd0: packed_payload_q[31:24] <= memory_read_sample_w;
                    3'd1: packed_payload_q[23:16] <= memory_read_sample_w;
                    3'd2: packed_payload_q[15:8]  <= memory_read_sample_w;
                    default: packed_payload_q[7:0] <= memory_read_sample_w;
                    endcase
                    packed_read_offset_q    <= packed_next_offset_w;
                    packed_remaining_q      <= packed_remaining_q - 32'd1;
                    packed_fill_count_q     <= packed_fill_count_q + 3'd1;
                    packed_sample_valid_q   <= 1'b0;
                    if (packed_fill_count_q == 3'd3 || packed_remaining_q == 32'd1)
                        packed_send_pending_q <= 1'b1;
                end
            end
            else
                packed_readout_active_q <= 1'b0;
        end
    end
end

endmodule
