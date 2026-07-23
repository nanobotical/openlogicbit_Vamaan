module rah_decoder #(
    parameter APP_ID_WIDTH = 8,
    parameter DATA_LEN_WIDTH = 32,
    parameter SEQUENCE_ID_WIDTH = 8,
    parameter DATA_WIDTH_BYTES = 6,
    parameter DATA_WIDTH = DATA_WIDTH_BYTES * 8,
    parameter TOTAL_APPS = 1
) (
    /* rah raw input variables */
    input                                   clk,
    input                                   rst,

    input [DATA_WIDTH-1:0]                  mipi_data,
    input                                   mipi_rx_valid,

    /* apps i/o definition */
    input                                   rd_clk,
    input [TOTAL_APPS-1:0]                  request_data,

    output reg                              end_of_packet = 0,
    output [TOTAL_APPS-1:0]                 data_queue_empty,
    output [TOTAL_APPS-1:0]                 data_queue_almost_empty,
    output [(TOTAL_APPS*DATA_WIDTH)-1:0]    rd_data,
    output [TOTAL_APPS-1:0]                 error
);

/* state machine definition */
localparam IDLE = 3'd0,
    HEADER = 3'd1,
    DATA = 3'd2,
    FOOTER = 3'd3;

/* controller definitions */
localparam SOF = 48'hEA_FF_99_DE_AD_FF,
    EOF = 48'hEA_FF_99_DE_AD_AA;

reg [2:0] state = 0;
reg [DATA_LEN_WIDTH-1:0] packet_length = 0;
reg [APP_ID_WIDTH-1:0] app_id = 0;
reg [TOTAL_APPS-1:0] error_reg = 0;
reg valid = 0;

/* fifo definitions */
reg [TOTAL_APPS-1:0] fifo_we = 0;
reg [DATA_WIDTH-1:0] wdata = 0;

genvar i;
generate
    for (i = 0; i < TOTAL_APPS; i = i + 1) begin: FIFO_BLOCKS
        async_fifo ff (
            .a_rst_i        (rst),
            .wr_clk_i       (clk),
            .wr_en_i        (fifo_we[i]),
            .wdata          (wdata),
            .rd_clk_i       (rd_clk),
            .rd_en_i        (request_data[i]),
            .rdata          (rd_data[i * DATA_WIDTH +: DATA_WIDTH]),
            .full_o         (),
            .empty_o        (data_queue_empty[i]),
            .almost_empty_o (data_queue_almost_empty[i])
        );
    end
endgenerate

reg [SEQUENCE_ID_WIDTH-1:0] sequence_id = 8'hFF;
reg take_new_sequence_id = 1;

wire [SEQUENCE_ID_WIDTH-1:0] next_sequence_id;
assign next_sequence_id = (sequence_id == 8'hFF) ? 0 : sequence_id + 1;

always @(posedge clk) begin
    if (rst)
        valid <= 1'b0;
    else
        valid <= mipi_rx_valid;
end


/* state machine */
always @(posedge clk) begin
    if (rst) begin
        state <= IDLE;
        packet_length <= {DATA_LEN_WIDTH{1'b0}};
        app_id <= {APP_ID_WIDTH{1'b0}};
        error_reg <= {TOTAL_APPS{1'b0}};
        fifo_we <= {TOTAL_APPS{1'b0}};
        wdata <= {DATA_WIDTH{1'b0}};
        sequence_id <= {SEQUENCE_ID_WIDTH{1'b1}};
        take_new_sequence_id <= 1'b1;
        end_of_packet <= 1'b0;
    end else if (valid) begin
        case (state)
            /* wait for the start of frame to be received */
            IDLE: begin
                if (mipi_data == SOF) begin
                    state <= HEADER;
                end
                end_of_packet <= 0;
            end

            /* get header of the data */
            HEADER: begin
                app_id <= mipi_data[DATA_WIDTH - 1 -: APP_ID_WIDTH] - 3;
                packet_length <=
                    mipi_data[DATA_WIDTH - APP_ID_WIDTH - 1
                        -: DATA_LEN_WIDTH];
                sequence_id <= mipi_data[0 +: SEQUENCE_ID_WIDTH];

                take_new_sequence_id <= 0;

                if ((next_sequence_id == mipi_data[0 +: SEQUENCE_ID_WIDTH]) |
                        take_new_sequence_id) begin
                    state <= DATA;
                end else begin
                    error_reg[mipi_data[DATA_WIDTH - 1 -: APP_ID_WIDTH] - 3] <= 1;
                    state <= IDLE;
                end
            end

            /* receive the data and store that into the FIFO */
            DATA: begin
                fifo_we[app_id] <= 1;
                wdata <= mipi_data;

                if (packet_length > 1) begin
                    packet_length <= packet_length - 1;
                end else begin
                    state <= FOOTER;
                end
            end

            /* check if there is a error or not */
            FOOTER: begin
                fifo_we[app_id] <= 0;
                state <= IDLE;
                error_reg[app_id] <= (mipi_data != EOF);
                end_of_packet <= 1;
            end
        endcase
    end else begin
        fifo_we <= 0;
    end
end

assign error = error_reg;

endmodule
