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
//   0x82: STATUS  [39:32] flags,           [31:0] captured samples
//   0x7f: ERROR   [39:32] echoed command,  [7:0] error code
//   0xa0: SAMPLE  [39: 0] sample, with captured inputs in the low bits
//   0x41: stream all captured samples as SAMPLE packets after one ACK.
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

localparam CMD_INFO      = 8'h01;
localparam CMD_SET_DIV   = 8'h10;
localparam CMD_SET_COUNT = 8'h11;
localparam CMD_ARM       = 8'h20;
localparam CMD_ABORT     = 8'h21;
localparam CMD_STATUS    = 8'h30;
localparam CMD_READ      = 8'h40;
localparam CMD_READ_START = 8'h41;

localparam RESP_ACK      = 8'h80;
localparam RESP_INFO     = 8'h81;
localparam RESP_STATUS   = 8'h82;
localparam RESP_ERROR    = 8'h7f;
localparam RESP_SAMPLE   = 8'ha0;

localparam ERR_BAD_CMD   = 8'h01;
localparam ERR_BUSY      = 8'h02;
localparam ERR_NO_DATA   = 8'h03;

localparam STATE_IDLE    = 3'd0;
localparam STATE_WAIT0   = 3'd1;
localparam STATE_WAIT1   = 3'd2;
localparam STATE_POP     = 3'd3;
localparam STATE_EXEC    = 3'd4;

reg [2:0] state_q;
reg [RAH_PACKET_WIDTH-1:0] cmd_q;

reg [31:0] sample_div_q;
reg [31:0] div_count_q;
reg [31:0] requested_samples_q;
reg [SAMPLE_DEPTH_W:0] capture_count_q;
reg [SAMPLE_DEPTH_W:0] read_remaining_q;
reg [SAMPLE_DEPTH_W-1:0] write_ptr_q;
reg [SAMPLE_DEPTH_W-1:0] read_ptr_q;

reg capture_active_q;
reg capture_done_q;
reg overflow_q;

reg [RAH_PACKET_WIDTH-1:0] pending_frame_q;
reg pending_valid_q;
reg readout_active_q;

reg [NUM_CHANNELS-1:0] sample_mem [0:SAMPLE_DEPTH-1];

wire [7:0]  cmd_w     = cmd_q[47:40];
wire [31:0] value_w   = cmd_q[31:0];
wire [31:0] depth_w   = SAMPLE_DEPTH[31:0];
wire [31:0] target_w  = (requested_samples_q == 32'd0 || requested_samples_q > depth_w) ?
                         depth_w : requested_samples_q;

wire capture_tick_w = capture_active_q && (div_count_q == 32'd0);

task queue_response;
    input [RAH_PACKET_WIDTH-1:0] frame;
begin
    pending_frame_q <= frame;
    pending_valid_q <= 1'b1;
end
endtask

always @(posedge clk)
begin
    if (rst)
    begin
        send_data           <= 1'b0;
        resp_frame          <= {RAH_PACKET_WIDTH{1'b0}};
        pending_frame_q     <= {RAH_PACKET_WIDTH{1'b0}};
        pending_valid_q     <= 1'b0;
        readout_active_q    <= 1'b0;
        request_data        <= 1'b0;
        state_q             <= STATE_IDLE;
        cmd_q               <= {RAH_PACKET_WIDTH{1'b0}};
        sample_div_q        <= 32'd0;
        div_count_q         <= 32'd0;
        requested_samples_q <= SAMPLE_DEPTH[31:0];
        capture_count_q     <= {(SAMPLE_DEPTH_W+1){1'b0}};
        read_remaining_q    <= {(SAMPLE_DEPTH_W+1){1'b0}};
        write_ptr_q         <= {SAMPLE_DEPTH_W{1'b0}};
        read_ptr_q          <= {SAMPLE_DEPTH_W{1'b0}};
        capture_active_q    <= 1'b0;
        capture_done_q      <= 1'b0;
        overflow_q          <= 1'b0;
    end
    else
    begin
        send_data    <= 1'b0;
        request_data <= 1'b0;

        if (pending_valid_q && !wr_fifo_full)
        begin
            resp_frame      <= pending_frame_q;
            send_data       <= 1'b1;
            pending_valid_q <= 1'b0;
        end

        if (capture_active_q)
        begin
            if (div_count_q == 32'd0)
                div_count_q <= sample_div_q;
            else
                div_count_q <= div_count_q - 32'd1;

            if (capture_tick_w)
            begin
                sample_mem[write_ptr_q] <= sample_i;
                write_ptr_q             <= write_ptr_q + {{(SAMPLE_DEPTH_W-1){1'b0}}, 1'b1};
                capture_count_q         <= capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};

                if (capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1} >= target_w[SAMPLE_DEPTH_W:0])
                begin
                    capture_active_q <= 1'b0;
                    capture_done_q   <= 1'b1;
                    read_ptr_q       <= {SAMPLE_DEPTH_W{1'b0}};
                    read_remaining_q <= capture_count_q + {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
                end
            end
        end

        case (state_q)
        STATE_IDLE:
        begin
            if (!readout_active_q && !pending_valid_q && !data_queue_empty)
            begin
                request_data <= 1'b1;
                state_q      <= STATE_WAIT0;
            end
        end

        STATE_WAIT0:
            state_q <= STATE_WAIT1;

        STATE_WAIT1:
            state_q <= STATE_POP;

        STATE_POP:
        begin
            cmd_q   <= data_frame;
            state_q <= STATE_EXEC;
        end

        STATE_EXEC:
        begin
            if (!pending_valid_q)
            begin
                case (cmd_w)
                CMD_INFO:
                    queue_response({RESP_INFO, NUM_CHANNELS[7:0], depth_w});

                CMD_SET_DIV:
                begin
                    sample_div_q <= value_w;
                    queue_response({RESP_ACK, CMD_SET_DIV, value_w});
                end

                CMD_SET_COUNT:
                begin
                    requested_samples_q <= value_w;
                    queue_response({RESP_ACK, CMD_SET_COUNT, value_w});
                end

                CMD_ARM:
                begin
                    if (capture_active_q)
                        queue_response({RESP_ERROR, CMD_ARM, 24'b0, ERR_BUSY});
                    else
                    begin
                        capture_active_q <= 1'b1;
                        capture_done_q   <= 1'b0;
                        overflow_q       <= 1'b0;
                        div_count_q      <= 32'd0;
                        capture_count_q  <= {(SAMPLE_DEPTH_W+1){1'b0}};
                        read_remaining_q <= {(SAMPLE_DEPTH_W+1){1'b0}};
                        readout_active_q <= 1'b0;
                        write_ptr_q      <= {SAMPLE_DEPTH_W{1'b0}};
                        read_ptr_q       <= {SAMPLE_DEPTH_W{1'b0}};
                        queue_response({RESP_ACK, CMD_ARM, target_w});
                    end
                end

                CMD_ABORT:
                begin
                    capture_active_q <= 1'b0;
                    capture_done_q   <= 1'b0;
                    readout_active_q <= 1'b0;
                    queue_response({RESP_ACK, CMD_ABORT, 32'd0});
                end

                CMD_STATUS:
                    queue_response({RESP_STATUS,
                                    5'b0, overflow_q, capture_done_q, capture_active_q,
                                    {{(32-SAMPLE_DEPTH_W-1){1'b0}}, capture_count_q}});

                CMD_READ:
                begin
                    if (!capture_done_q || read_remaining_q == {(SAMPLE_DEPTH_W+1){1'b0}})
                        queue_response({RESP_ERROR, CMD_READ, 24'b0, ERR_NO_DATA});
                    else
                    begin
                        queue_response({RESP_SAMPLE,
                                        {(40-NUM_CHANNELS){1'b0}},
                                        sample_mem[read_ptr_q]});
                        read_ptr_q       <= read_ptr_q + {{(SAMPLE_DEPTH_W-1){1'b0}}, 1'b1};
                        read_remaining_q <= read_remaining_q - {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
                    end
                end

                CMD_READ_START:
                begin
                    if (!capture_done_q || read_remaining_q == {(SAMPLE_DEPTH_W+1){1'b0}})
                        queue_response({RESP_ERROR, CMD_READ_START, 24'b0, ERR_NO_DATA});
                    else
                    begin
                        readout_active_q <= 1'b1;
                        queue_response({RESP_ACK, CMD_READ_START,
                                        {{(32-SAMPLE_DEPTH_W-1){1'b0}}, read_remaining_q}});
                    end
                end

                default:
                    queue_response({RESP_ERROR, cmd_w, 24'b0, ERR_BAD_CMD});
                endcase

                state_q <= STATE_IDLE;
            end
        end

        default:
            state_q <= STATE_IDLE;
        endcase

        if (readout_active_q && !pending_valid_q && !wr_fifo_full)
        begin
            queue_response({RESP_SAMPLE,
                            {(40-NUM_CHANNELS){1'b0}},
                            sample_mem[read_ptr_q]});
            read_ptr_q       <= read_ptr_q + {{(SAMPLE_DEPTH_W-1){1'b0}}, 1'b1};
            read_remaining_q <= read_remaining_q - {{SAMPLE_DEPTH_W{1'b0}}, 1'b1};
            if (read_remaining_q == {{SAMPLE_DEPTH_W{1'b0}}, 1'b1})
                readout_active_q <= 1'b0;
        end
    end
end

endmodule
