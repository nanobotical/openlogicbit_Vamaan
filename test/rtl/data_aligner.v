module data_aligner #(
    parameter DATA_WIDTH_BYTES = 6,
    parameter DATA_WIDTH = DATA_WIDTH_BYTES * 8
) (
    input                       clk,

    input [DATA_WIDTH-1:0]      mipi_data,
    input                       end_of_packet,
    input                       rx_valid,

    output reg [DATA_WIDTH-1:0] aligned_data = 0
);

reg find_index = 1;
reg [DATA_WIDTH-1:0] stored_data = 0;
reg [2:0] index = 0;

wire [2:0] offset;
wire [DATA_WIDTH-1:0] reversed_data;
wire [DATA_WIDTH-1:0] mid_data;

genvar i;
generate
    for (i = 0; i < DATA_WIDTH_BYTES; i = i + 1) begin: OFFSET_GEN
        wire [2:0] offset_tmp;

        /* reverse the data as MIPI receives it reverse order */
        assign reversed_data[((DATA_WIDTH_BYTES - i) * 8) - 1 -: 8] =
            mipi_data[i * 8 +: 8];

        /* find the offset of the data */
        if (i == 0)
            assign offset = reversed_data[DATA_WIDTH - 1 : (i*8)] == 0
                    ? 0 : OFFSET_GEN[i+1].offset_tmp;
        else if (i == DATA_WIDTH_BYTES - 1)
            assign offset_tmp = reversed_data[DATA_WIDTH - 1 : (i*8)] == 0
                    ? DATA_WIDTH_BYTES - i : DATA_WIDTH_BYTES;
        else
            assign offset_tmp = reversed_data[DATA_WIDTH - 1 : (i*8)] == 0
                    ? DATA_WIDTH_BYTES - i : OFFSET_GEN[i+1].offset_tmp;

        /* get aligned data byte by byte */
        assign mid_data[i * 8 +: 8] = index < (i + 1)
                ? stored_data[(i - index) * 8 +: 8]
                : reversed_data[((DATA_WIDTH_BYTES - index) + i) * 8 +: 8];
    end
endgenerate

always @(posedge clk) begin
    if (rx_valid) begin
        if (find_index) begin
            if (offset != 0) begin
                stored_data <= reversed_data;
                index <= offset;
                find_index <= 0;
            end
        end else begin
            stored_data <= reversed_data;

            if (end_of_packet) begin
                find_index <= 1;
            end
        end
    end

    if (index == DATA_WIDTH_BYTES)
        aligned_data <= stored_data;
    else
        aligned_data <= mid_data;
end

endmodule
