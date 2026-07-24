`timescale 1ns/1ps

module tb_openlogicbit_capture_boundaries;
localparam RAH_PACKET_WIDTH = 48;
localparam SAMPLE_DEPTH = 8;
localparam SAMPLE_DEPTH_W = 3;

localparam CMD_RESET      = 8'h22;
localparam CMD_SET_COUNT  = 8'h11;
localparam CMD_ARM        = 8'h20;
localparam CMD_READ_START = 8'h41;
localparam RESP_ACK       = 8'h80;
localparam RESP_SAMPLE    = 8'ha0;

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
integer sample_count = 0;
integer expected_count = 0;
reg [7:0] first_sample = 8'h00;
reg [7:0] last_sample = 8'h00;
reg have_first_sample = 1'b0;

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
    input [31:0] value;
begin
    @(posedge clk);
    data_frame <= {cmd, 8'h00, value};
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

task run_case;
    input [31:0] requested;
    input integer expected;
begin
    sample_count = 0;
    expected_count = expected;
    have_first_sample = 1'b0;
    first_sample = 8'h00;
    last_sample = 8'h00;

    send_cmd(CMD_RESET, 32'd0);
    wait_ack();
    if (dut.capture_count_q !== 0 || dut.read_remaining_q !== 0 || dut.read_index_q !== 0)
    begin
        $display("BAD_RESET_STATE capture=%0d read_remaining=%0d read_index=%0d",
                 dut.capture_count_q, dut.read_remaining_q, dut.read_index_q);
        $fatal;
    end

    send_cmd(CMD_SET_COUNT, requested);
    wait_ack();
    send_cmd(CMD_ARM, 32'd0);
    wait_ack();

    wait (dut.capture_done_q);
    @(posedge clk);
    if (dut.capture_count_q !== expected)
    begin
        $display("BAD_CAPTURE_COUNT requested=%0d expected=%0d got=%0d",
                 requested, expected, dut.capture_count_q);
        $fatal;
    end
    if (dut.read_remaining_q !== expected)
    begin
        $display("BAD_READ_REMAINING_LOAD requested=%0d expected=%0d got=%0d",
                 requested, expected, dut.read_remaining_q);
        $fatal;
    end
    if (dut.read_index_q !== 0)
    begin
        $display("BAD_READ_INDEX_INIT requested=%0d got=%0d", requested, dut.read_index_q);
        $fatal;
    end
    if (expected == SAMPLE_DEPTH && dut.write_ptr_q !== 0)
    begin
        $display("BAD_WRITE_PTR_WRAP requested=%0d write_ptr=%0d", requested, dut.write_ptr_q);
        $fatal;
    end

    send_cmd(CMD_READ_START, expected[31:0]);
    wait_ack();
    wait (sample_count == expected);
    @(posedge clk);
    if (dut.read_remaining_q !== 0 || dut.readout_remaining_q !== 0)
    begin
        $display("BAD_READOUT_REMAINING requested=%0d read=%0d readout=%0d",
                 requested, dut.read_remaining_q, dut.readout_remaining_q);
        $fatal;
    end
    if (dut.read_index_q !== expected)
    begin
        $display("BAD_FINAL_READ_INDEX requested=%0d expected=%0d got=%0d",
                 requested, expected, dut.read_index_q);
        $fatal;
    end
    if (last_sample !== first_sample + expected[7:0] - 8'd1)
    begin
        $display("BAD_BOUNDARY_SAMPLE_SEQUENCE requested=%0d first=%0d last=%0d",
                 requested, first_sample, last_sample);
        $fatal;
    end
end
endtask

always @(posedge clk)
begin
    cycle_count <= cycle_count + 1;
    sample_i <= sample_i + 8'd1;

    if (send_data && resp_frame[47:40] == RESP_SAMPLE)
    begin
        if (resp_frame[39:8] !== sample_count[31:0])
        begin
            $display("BAD_BOUNDARY_INDEX expected=%0d got=%0d frame=%h",
                     sample_count, resp_frame[39:8], resp_frame);
            $fatal;
        end
        if (!have_first_sample)
        begin
            first_sample <= resp_frame[7:0];
            have_first_sample <= 1'b1;
        end
        else if (resp_frame[7:0] !== last_sample + 8'd1)
        begin
            $display("BAD_BOUNDARY_SAMPLE_STEP previous=%0d current=%0d index=%0d",
                     last_sample, resp_frame[7:0], sample_count);
            $fatal;
        end
        last_sample <= resp_frame[7:0];
        sample_count <= sample_count + 1;
    end

    if (cycle_count > 10000)
    begin
        $display("TIMEOUT boundary samples=%0d expected=%0d", sample_count, expected_count);
        $fatal;
    end
end

initial
begin
    repeat (8) @(posedge clk);
    rst <= 1'b0;

    run_case(32'd1, 1);
    run_case(SAMPLE_DEPTH[31:0], SAMPLE_DEPTH);
    run_case(32'd0, SAMPLE_DEPTH);

    $display("PASS capture_boundaries");
    $finish;
end

endmodule
