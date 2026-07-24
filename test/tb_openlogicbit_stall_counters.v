`timescale 1ns/1ps

module tb_openlogicbit_stall_counters;
localparam RAH_PACKET_WIDTH = 48;
localparam SAMPLE_DEPTH = 1024;
localparam SAMPLE_DEPTH_W = 10;

localparam CMD_ABORT      = 8'h21;
localparam CMD_RESET      = 8'h22;
localparam CMD_CONT_START = 8'h23;
localparam CMD_PAUSE      = 8'h25;
localparam CMD_RESUME     = 8'h26;
localparam RESP_ACK       = 8'h80;

reg clk = 1'b0;
reg rst = 1'b1;
reg data_queue_empty = 1'b1;
reg [RAH_PACKET_WIDTH-1:0] data_frame = {RAH_PACKET_WIDTH{1'b0}};
reg wr_fifo_full = 1'b0;
reg [7:0] sample_i = 8'h00;

wire request_data;
wire [RAH_PACKET_WIDTH-1:0] resp_frame;
wire send_data;

integer cycle_count = 0;
reg [31:0] max_before = 32'd0;
reg [31:0] shorter_run_observed = 32'd0;
reg [31:0] abort_current = 32'd0;
reg [31:0] abort_max = 32'd0;

always #5 clk = ~clk;

openlogicbit_rah_app #(
    .RAH_PACKET_WIDTH(RAH_PACKET_WIDTH),
    .SAMPLE_DEPTH(SAMPLE_DEPTH),
    .SAMPLE_DEPTH_W(SAMPLE_DEPTH_W)
) dut (
    .clk(clk),
    .rst(rst),
    .data_queue_empty(data_queue_empty),
    .data_queue_almost_empty(data_queue_empty),
    .data_frame(data_frame),
    .request_data(request_data),
    .wr_fifo_full(wr_fifo_full),
    .resp_frame(resp_frame),
    .send_data(send_data),
    .sample_i(sample_i)
);

task send_cmd;
    input [7:0] cmd;
begin
    @(posedge clk);
    data_frame <= {cmd, 8'h00, 32'd0};
    data_queue_empty <= 1'b0;
    wait (request_data);
    @(posedge clk);
    data_queue_empty <= 1'b1;
end
endtask

task wait_ack;
begin
    wait (send_data && resp_frame[47:40] == RESP_ACK);
    @(posedge clk);
end
endtask

task start_continuous;
begin
    send_cmd(CMD_CONT_START);
    wait_ack();
end
endtask

task start_stall;
begin
    send_cmd(CMD_PAUSE);
    wait_ack();
    wait (dut.capture_paused_q);
end
endtask

task stop_stall;
begin
    send_cmd(CMD_RESUME);
    wait_ack();
    wait (!dut.capture_paused_q);
    wait (dut.current_stall_samples_q == 32'd0);
    repeat (2) @(posedge clk);
end
endtask

always @(posedge clk)
begin
    cycle_count <= cycle_count + 1;
    sample_i <= sample_i + 8'd1;

    if (cycle_count > 20000)
    begin
        $display("TIMEOUT stall current=%0d max=%0d paused=%0d",
                 dut.current_stall_samples_q, dut.max_stall_samples_q,
                 dut.capture_paused_q);
        $fatal;
    end
end

initial
begin
    repeat (8) @(posedge clk);
    rst <= 1'b0;

    if (dut.current_stall_samples_q !== 32'd0 || dut.max_stall_samples_q !== 32'd0)
    begin
        $display("BAD_INITIAL_STALL current=%0d max=%0d",
                 dut.current_stall_samples_q, dut.max_stall_samples_q);
        $fatal;
    end

    send_cmd(CMD_RESET);
    wait_ack();
    start_continuous();

    if (dut.current_stall_samples_q !== 32'd0 || dut.max_stall_samples_q !== 32'd0)
    begin
        $display("BAD_STALL_LENGTH_ZERO current=%0d max=%0d",
                 dut.current_stall_samples_q, dut.max_stall_samples_q);
        $fatal;
    end

    start_stall();
    wait (dut.current_stall_samples_q >= 32'd1);
    repeat (2) @(posedge clk);
    if (dut.max_stall_samples_q < 32'd1)
    begin
        $display("BAD_STALL_LENGTH_ONE current=%0d max=%0d",
                 dut.current_stall_samples_q, dut.max_stall_samples_q);
        $fatal;
    end

    wait (dut.current_stall_samples_q >= 32'd8);
    stop_stall();
    max_before = dut.max_stall_samples_q;

    start_stall();
    wait (dut.current_stall_samples_q >= 32'd1);
    shorter_run_observed = dut.current_stall_samples_q;
    stop_stall();
    if (dut.max_stall_samples_q < max_before)
    begin
        $display("BAD_MAX_DECREASE shorter=%0d before=%0d after=%0d",
                 shorter_run_observed, max_before, dut.max_stall_samples_q);
        $fatal;
    end

    start_stall();
    wait (dut.current_stall_samples_q > max_before + 32'd4);
    stop_stall();
    if (dut.max_stall_samples_q <= max_before)
    begin
        $display("BAD_NEW_MAX before=%0d after=%0d", max_before, dut.max_stall_samples_q);
        $fatal;
    end

    start_stall();
    wait (dut.current_stall_samples_q >= 32'd1);
    @(negedge clk);
    force dut.current_stall_samples_q = 32'hffff_fffe;
    force dut.max_stall_samples_q = 32'hffff_fffe;
    force dut.stall_max_update_q = 1'b0;
    @(posedge clk);
    release dut.current_stall_samples_q;
    release dut.max_stall_samples_q;
    release dut.stall_max_update_q;
    repeat (4) @(posedge clk);
    if (dut.max_stall_samples_q !== 32'hffff_ffff)
    begin
        $display("BAD_STALL_OVERFLOW_MAX max=%h current=%h",
                 dut.max_stall_samples_q, dut.current_stall_samples_q);
        $fatal;
    end
    stop_stall();

    start_stall();
    wait (dut.current_stall_samples_q >= 32'd1);
    send_cmd(CMD_RESET);
    wait_ack();
    if (dut.current_stall_samples_q !== 32'd0 || dut.max_stall_samples_q !== 32'd0)
    begin
        $display("BAD_RESET_DURING_STALL current=%0d max=%0d",
                 dut.current_stall_samples_q, dut.max_stall_samples_q);
        $fatal;
    end

    start_continuous();
    start_stall();
    wait (dut.current_stall_samples_q >= 32'd1);
    send_cmd(CMD_ABORT);
    wait_ack();
    abort_current = dut.current_stall_samples_q;
    abort_max = dut.max_stall_samples_q;
    if (dut.capture_active_q || dut.capture_paused_q || dut.continuous_mode_q || dut.page_wait_q)
    begin
        $display("BAD_ABORT_STATE active=%0d paused=%0d continuous=%0d page_wait=%0d",
                 dut.capture_active_q, dut.capture_paused_q,
                 dut.continuous_mode_q, dut.page_wait_q);
        $fatal;
    end
    repeat (4) @(posedge clk);
    if (dut.current_stall_samples_q !== abort_current ||
        dut.max_stall_samples_q < abort_max)
    begin
        $display("BAD_ABORT_DURING_STALL current_before=%0d current_after=%0d max_before=%0d max_after=%0d",
                 abort_current, dut.current_stall_samples_q,
                 abort_max, dut.max_stall_samples_q);
        $fatal;
    end

    $display("PASS stall_counters");
    $finish;
end

endmodule
