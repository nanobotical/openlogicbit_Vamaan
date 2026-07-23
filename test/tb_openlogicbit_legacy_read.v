`timescale 1ns/1ps

module tb_openlogicbit_legacy_read;
localparam RAH_PACKET_WIDTH = 48;
localparam SAMPLE_DEPTH = 64;
localparam SAMPLE_DEPTH_W = 6;

localparam RESP_ACK    = 8'h80;
localparam RESP_SAMPLE = 8'ha0;

reg clk = 1'b0;
reg rst = 1'b1;
reg data_queue_empty = 1'b1;
reg [RAH_PACKET_WIDTH-1:0] data_frame = {RAH_PACKET_WIDTH{1'b0}};
reg wr_fifo_full = 1'b0;
reg [7:0] sample_i = 8'h00;

wire request_data;
wire [RAH_PACKET_WIDTH-1:0] resp_frame;
wire send_data;

integer sample_count = 0;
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

always @(posedge clk)
begin
    cycle_count <= cycle_count + 1;
    sample_i <= sample_i + 8'd1;

    if (send_data && resp_frame[47:40] == RESP_SAMPLE)
    begin
        if (resp_frame[39:8] !== sample_count[31:0])
        begin
            $display("BAD_INDEX expected=%0d got=%0d frame=%h",
                     sample_count, resp_frame[39:8], resp_frame);
            $fatal;
        end
        sample_count <= sample_count + 1;
    end

    if (cycle_count > 5000)
    begin
        $display("TIMEOUT samples=%0d", sample_count);
        $fatal;
    end
end

initial
begin
    repeat (8) @(posedge clk);
    rst <= 1'b0;

    send_cmd(8'h22, 32'd0);
    wait (send_data && resp_frame[47:40] == RESP_ACK);

    send_cmd(8'h11, 32'd4);
    wait (send_data && resp_frame[47:40] == RESP_ACK);

    send_cmd(8'h20, 32'd0);
    wait (send_data && resp_frame[47:40] == RESP_ACK);

    repeat (40) @(posedge clk);

    send_cmd(8'h40, 32'd0);
    wait (send_data && resp_frame[47:40] == RESP_SAMPLE);
    send_cmd(8'h40, 32'd0);
    wait (sample_count == 2);

    $display("PASS legacy_samples=%0d", sample_count);
    $finish;
end

endmodule
