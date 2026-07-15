module rrq #(
    parameter APP_ID_WIDTH = 8,
    parameter TOTAL_APPS = 1,
    parameter FIFO_ADD_WIDTH = 9
) (
    input clk,
    input [TOTAL_APPS-1:0] data_queue_empty,
    input read_done,
    input is_busy,

    output reg read_queue = 0,
    output reg [APP_ID_WIDTH-1:0] app_id = 0 
);

reg [$clog2(TOTAL_APPS):0] cnt = 0;
reg get_ack = 0;
reg prev_read_done = 0;
reg [APP_ID_WIDTH-1:0] prev_app_id = 0;

always @(posedge clk) begin
    prev_read_done <= read_done;

    if (~get_ack & (~&data_queue_empty)) begin
        if (~data_queue_empty[cnt] & ~is_busy) begin
            read_queue <= 1;
            get_ack <= 1;
            app_id <= cnt;
        end else begin
            if (data_queue_empty[cnt])
                cnt <= cnt < (TOTAL_APPS - 1) ? cnt + 1 : 0;
        end
    end else begin
        if (read_done & ~prev_read_done) begin
            cnt <= cnt < (TOTAL_APPS - 1) ? cnt + 1 : 0;
            prev_app_id <= app_id;
            get_ack <= 0;
            read_queue <= 0;
        end
    end
end

endmodule
