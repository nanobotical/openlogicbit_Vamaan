`timescale 1ns/1ps

module tb_openlogicbit_status_response;
localparam RAH_PACKET_WIDTH = 48;
localparam SAMPLE_DEPTH = 64;
localparam SAMPLE_DEPTH_W = 6;

localparam CMD_STATUS  = 8'h30;
localparam RESP_STATUS = 8'h82;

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

task send_status;
    input [7:0] selector;
begin
    @(posedge clk);
    data_frame <= {CMD_STATUS, selector, 32'd0};
    data_queue_empty <= 1'b0;
    wait (request_data);
    @(posedge clk);
    data_queue_empty <= 1'b1;
end
endtask

always @(posedge clk)
begin
    cycle_count <= cycle_count + 1;
    sample_i <= sample_i + 8'd1;

    if (cycle_count > 1000)
    begin
        $display("TIMEOUT status_valid=%0d state=%0d", dut.ctrl_valid_q, dut.cmd_state_q);
        $fatal;
    end
end

initial
begin
    repeat (8) @(posedge clk);
    rst <= 1'b0;

    send_status(8'd2);
    wait (send_data);
    if (resp_frame[47:40] !== RESP_STATUS)
    begin
        $display("BAD_STATUS_TYPE frame=%h", resp_frame);
        $fatal;
    end
    if (resp_frame[31:0] !== 32'd0)
    begin
        $display("BAD_STATUS_VALUE expected=0 got=%0d frame=%h", resp_frame[31:0], resp_frame);
        $fatal;
    end

    @(posedge clk);
    send_status(8'd1);
    wait (send_data);
    if (resp_frame[47:40] !== RESP_STATUS)
    begin
        $display("BAD_STATUS_TYPE_2 frame=%h", resp_frame);
        $fatal;
    end

    $display("PASS status_response");
    $finish;
end

endmodule
