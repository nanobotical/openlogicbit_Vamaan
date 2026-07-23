`timescale 1ns/1ps

module tb_openlogicbit_bulk_read;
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

integer sent_count = 0;
integer sample_count = 0;
integer cycle_count = 0;
integer app_read_req_count = 0;
integer ram_read_en_count = 0;
integer ram_result_valid_count = 0;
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

always @(posedge clk)
begin
    cycle_count <= cycle_count + 1;
    sample_i <= sample_i + 8'd1;

    if (dut.ram_read_req_q)
        app_read_req_count <= app_read_req_count + 1;
    if (dut.u_sample_ram.read_en_q)
        ram_read_en_count <= ram_read_en_count + 1;
    if (dut.u_sample_ram.read_result_valid_q)
        ram_result_valid_count <= ram_result_valid_count + 1;
    if (!dut.readout_active_q && dut.readout_remaining_q == 0 && dut.ram_read_req_q)
    begin
        $display("EXTRA_READ_REQ_AFTER_DONE");
        $fatal;
    end

    if (send_data)
    begin
        sent_count <= sent_count + 1;
        if (resp_frame[47:40] == RESP_SAMPLE)
        begin
            if (resp_frame[39:8] !== sample_count[31:0])
            begin
                $display("BAD_INDEX expected=%0d got=%0d frame=%h",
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
                $display("BAD_SAMPLE_SEQUENCE previous=%0d current=%0d index=%0d",
                         last_sample, resp_frame[7:0], sample_count);
                $fatal;
            end
            last_sample <= resp_frame[7:0];
            sample_count <= sample_count + 1;
        end
    end

    if (cycle_count > 5000)
    begin
        $display("TIMEOUT sent=%0d samples=%0d", sent_count, sample_count);
        $fatal;
    end
end

initial
begin
    repeat (8) @(posedge clk);
    rst <= 1'b0;

    send_cmd(8'h22, 32'd0);
    wait (send_data && resp_frame[47:40] == RESP_ACK);

    send_cmd(8'h11, 32'd16);
    wait (send_data && resp_frame[47:40] == RESP_ACK);

    send_cmd(8'h20, 32'd0);
    wait (send_data && resp_frame[47:40] == RESP_ACK);

    repeat (80) @(posedge clk);

    send_cmd(8'h41, 32'd16);
    wait (send_data && resp_frame[47:40] == RESP_ACK);

    wait (sample_count == 16);
    @(posedge clk);
    if (app_read_req_count != 16 || ram_read_en_count != 16 || ram_result_valid_count != 16)
    begin
        $display("BAD_READ_REQ_COUNTS app=%0d ram=%0d result=%0d",
                 app_read_req_count, ram_read_en_count, ram_result_valid_count);
        $fatal;
    end
    if (dut.read_remaining_q != 0 || dut.readout_remaining_q != 0)
    begin
        $display("BAD_REMAINING read=%0d readout=%0d",
                 dut.read_remaining_q, dut.readout_remaining_q);
        $fatal;
    end
    if (last_sample !== first_sample + 8'd15)
    begin
        $display("BAD_LAST_SAMPLE first=%0d last=%0d", first_sample, last_sample);
        $fatal;
    end
    $display("PASS sent=%0d samples=%0d", sent_count, sample_count);
    $finish;
end

endmodule
