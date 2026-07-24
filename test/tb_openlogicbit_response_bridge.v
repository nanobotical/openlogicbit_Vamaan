`timescale 1ns/1ps

module tb_openlogicbit_response_bridge;
localparam RAH_PACKET_WIDTH = 48;
localparam SAMPLE_DEPTH = 64;
localparam SAMPLE_DEPTH_W = 6;

localparam RESP_ACK    = 8'h80;
localparam RESP_SAMPLE = 8'ha0;

reg system_clk = 1'b0;
reg rx_pixel_clk = 1'b0;
reg sys_reset = 1'b1;
reg rx_reset = 1'b1;

reg data_queue_empty = 1'b1;
reg [RAH_PACKET_WIDTH-1:0] data_frame = {RAH_PACKET_WIDTH{1'b0}};
reg [7:0] sample_i = 8'h00;

wire request_data;
wire [RAH_PACKET_WIDTH-1:0] resp_frame;
wire send_data;

reg [RAH_PACKET_WIDTH-1:0] resp_to_rah = {RAH_PACKET_WIDTH{1'b0}};
reg [RAH_PACKET_WIDTH-1:0] resp_sys_payload = {RAH_PACKET_WIDTH{1'b0}};
reg [RAH_PACKET_WIDTH-1:0] resp_rx_payload = {RAH_PACKET_WIDTH{1'b0}};
reg resp_req_sys = 1'b0;
reg [2:0] resp_ack_sys_sync = 3'b000;
reg [2:0] resp_req_rx_sync = 3'b000;
reg resp_req_rx_seen = 1'b0;
reg resp_ack_rx = 1'b0;
reg resp_rx_valid = 1'b0;
reg resp_send_rx = 1'b0;

wire resp_pending_sys = resp_req_sys ^ resp_ack_sys_sync[2];
wire app_backpressure = resp_pending_sys | send_data;

integer rx_sent = 0;
integer rx_samples = 0;
integer cycle_count = 0;
integer expected_sample_index = 0;
reg [RAH_PACKET_WIDTH-1:0] prev_stream_frame = {RAH_PACKET_WIDTH{1'b0}};
reg prev_stream_valid = 1'b0;
reg prev_app_backpressure = 1'b0;
reg [RAH_PACKET_WIDTH-1:0] first_sample_frame = {RAH_PACKET_WIDTH{1'b0}};
reg [RAH_PACKET_WIDTH-1:0] last_sample_frame = {RAH_PACKET_WIDTH{1'b0}};
reg have_first_sample = 1'b0;

always #5 system_clk = ~system_clk;
always #20 rx_pixel_clk = ~rx_pixel_clk;

openlogicbit_rah_app #(
    .RAH_PACKET_WIDTH(RAH_PACKET_WIDTH),
    .SAMPLE_DEPTH(SAMPLE_DEPTH),
    .SAMPLE_DEPTH_W(SAMPLE_DEPTH_W)
) dut (
    .clk(system_clk),
    .rst(sys_reset),
    .data_queue_empty(data_queue_empty),
    .data_queue_almost_empty(data_queue_empty),
    .data_frame(data_frame),
    .request_data(request_data),
    .wr_fifo_full(app_backpressure),
    .resp_frame(resp_frame),
    .send_data(send_data),
    .sample_i(sample_i)
);

task send_cmd;
    input [7:0] cmd;
    input [31:0] value;
begin
    @(posedge system_clk);
    data_frame <= {cmd, 8'h00, value};
    data_queue_empty <= 1'b0;
    wait (request_data);
    @(posedge system_clk);
    data_queue_empty <= 1'b1;
end
endtask

always @(posedge system_clk)
begin
    cycle_count <= cycle_count + 1;
    sample_i <= sample_i + 8'd1;
    resp_ack_sys_sync <= {resp_ack_sys_sync[1:0], resp_ack_rx};

    if (prev_app_backpressure && prev_stream_valid &&
        dut.stream_frame_q !== prev_stream_frame)
    begin
        $display("STREAM_FRAME_CHANGED_DURING_BACKPRESSURE previous=%h current=%h",
                 prev_stream_frame, dut.stream_frame_q);
        $fatal;
    end

    if (sys_reset)
    begin
        resp_ack_sys_sync <= 3'b000;
        resp_sys_payload <= {RAH_PACKET_WIDTH{1'b0}};
        resp_req_sys <= 1'b0;
        prev_stream_frame <= {RAH_PACKET_WIDTH{1'b0}};
        prev_stream_valid <= 1'b0;
        prev_app_backpressure <= 1'b0;
    end
    else if (send_data && !resp_pending_sys)
    begin
        resp_sys_payload <= resp_frame;
        resp_req_sys <= ~resp_req_sys;
    end

    if (cycle_count > 10000)
    begin
        $display("TIMEOUT rx_sent=%0d rx_samples=%0d pending=%0d valid=%0d readout_active=%0d read_remaining=%0d readout_remaining=%0d stream_valid=%0d sample_valid=%0d ctrl_valid=%0d wr_full=%0d",
                 rx_sent, rx_samples, resp_pending_sys, resp_rx_valid,
                 dut.readout_active_q, dut.read_remaining_q,
                 dut.readout_remaining_q, dut.stream_valid_q,
                 dut.readout_sample_valid_q, dut.ctrl_valid_q,
                 app_backpressure);
        $fatal;
    end

    if (!sys_reset)
    begin
        prev_stream_frame <= dut.stream_frame_q;
        prev_stream_valid <= dut.stream_valid_q;
        prev_app_backpressure <= app_backpressure;
    end
end

always @(posedge rx_pixel_clk)
begin
    resp_req_rx_sync <= {resp_req_rx_sync[1:0], resp_req_sys};

    if (rx_reset)
    begin
        resp_req_rx_sync <= 3'b000;
        resp_req_rx_seen <= 1'b0;
        resp_ack_rx <= 1'b0;
        resp_rx_valid <= 1'b0;
        resp_rx_payload <= {RAH_PACKET_WIDTH{1'b0}};
        resp_send_rx <= 1'b0;
        resp_to_rah <= {RAH_PACKET_WIDTH{1'b0}};
    end
    else
    begin
        resp_send_rx <= 1'b0;

        if (resp_req_rx_sync[2] != resp_req_rx_seen && !resp_rx_valid)
        begin
            resp_rx_payload <= resp_sys_payload;
            resp_rx_valid <= 1'b1;
            resp_req_rx_seen <= resp_req_rx_sync[2];
        end

        if (resp_rx_valid)
        begin
            resp_to_rah <= resp_rx_payload;
            resp_send_rx <= 1'b1;
            resp_rx_valid <= 1'b0;
            resp_ack_rx <= resp_req_rx_seen;
        end
    end

    if (resp_send_rx)
    begin
        rx_sent <= rx_sent + 1;
        if (resp_to_rah[47:40] == RESP_SAMPLE)
        begin
            if (resp_to_rah[39:8] !== expected_sample_index[31:0])
            begin
                $display("BAD_RX_SAMPLE_INDEX expected=%0d got=%0d frame=%h",
                         expected_sample_index, resp_to_rah[39:8], resp_to_rah);
                $fatal;
            end
            if (!have_first_sample)
            begin
                first_sample_frame <= resp_to_rah;
                have_first_sample <= 1'b1;
            end
            last_sample_frame <= resp_to_rah;
            expected_sample_index <= expected_sample_index + 1;
            rx_samples <= rx_samples + 1;
        end
    end
end

initial
begin
    repeat (8) @(posedge system_clk);
    sys_reset <= 1'b0;
    rx_reset <= 1'b0;

    send_cmd(8'h22, 32'd0);
    wait (rx_sent >= 1);

    send_cmd(8'h11, 32'd16);
    wait (rx_sent >= 2);

    send_cmd(8'h20, 32'd0);
    wait (rx_sent >= 3);

    repeat (100) @(posedge system_clk);

    send_cmd(8'h41, 32'd16);
    wait (rx_samples == 16);

    if (first_sample_frame[39:8] !== 32'd0 || last_sample_frame[39:8] !== 32'd15)
    begin
        $display("BAD_FIRST_LAST first=%h last=%h", first_sample_frame, last_sample_frame);
        $fatal;
    end

    $display("PASS rx_sent=%0d rx_samples=%0d", rx_sent, rx_samples);
    $finish;
end

endmodule
