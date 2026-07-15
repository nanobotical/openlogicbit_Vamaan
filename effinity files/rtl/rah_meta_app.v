`include "rah_var_defs.vh"

module rah_meta_app #(
    parameter RAH_PACKET_WIDTH = 48,
    parameter APP_ID_WIDTH = 8,
    parameter TOTAL_APPS = 1,
    parameter DRAM_ADDRESS_WIDTH = 32,
    parameter CONFIGURATION_ID_WIDTH = 8,
    parameter DATA_PAYLOAD_WIDTH = 32,
    parameter APP_MODE_WIDTH = 2,
    parameter APP_USECASE_WIDTH = 2
) (
    input                                               clk,
    input [RAH_PACKET_WIDTH-1:0]                        in_data,
    input                                               q_empty,

    output reg                                          request_data = 0,
    output reg                                          w_en = 0,
    output reg [RAH_PACKET_WIDTH-1:0]                   out_data = 0,
    output reg [(2*TOTAL_APPS*DRAM_ADDRESS_WIDTH)-1:0]  dram_start_addr = 0,
    output reg [(2*TOTAL_APPS*DRAM_ADDRESS_WIDTH)-1:0]  dram_stop_addr = 0,
    output [(2*TOTAL_APPS*APP_MODE_WIDTH)-1:0]          dram_app_mode
);

localparam VERSION_CHECK = 8'h0;
localparam DRAM_CPU2FPGA_START_ADDR = 8'h1;
localparam DRAM_CPU2FPGA_STOP_ADDR = 8'h2;
localparam DRAM_FPGA2CPU_START_ADDR = 8'h3;
localparam DRAM_FPGA2CPU_STOP_ADDR = 8'h4;
localparam DRAM_APP_MODE = 8'h5;
localparam DRAM_SET_USECASE = 8'h6;
localparam DRAM_GET_USECASE = 8'h7;

reg [2:0] state = 0;
reg [CONFIGURATION_ID_WIDTH-1:0] config_id = 0;
reg [APP_ID_WIDTH-1:0] app_id = 0;
reg [DATA_PAYLOAD_WIDTH-1:0] data_payload = 0;

reg [(TOTAL_APPS*APP_USECASE_WIDTH)-1:0] app_usecase = 3'h2;
reg [(TOTAL_APPS*APP_USECASE_WIDTH)-1:0] app_mode = {TOTAL_APPS{3'h2}};

always @(posedge clk) begin
    case (state)
        0: begin
            w_en <= 0;
            out_data <= 0;

            if (~q_empty) begin
                state <= 1;
                request_data <= 1;
            end
        end

        1: begin
            request_data <= 0;
            state <= 2;
        end

        2: begin
            state <= 3;
            config_id <= in_data[RAH_PACKET_WIDTH - 1
                    : RAH_PACKET_WIDTH - CONFIGURATION_ID_WIDTH];
            app_id <= in_data[RAH_PACKET_WIDTH - CONFIGURATION_ID_WIDTH - 1
                    : RAH_PACKET_WIDTH - CONFIGURATION_ID_WIDTH - APP_ID_WIDTH];
            data_payload <= in_data[DATA_PAYLOAD_WIDTH - 1: 0];
        end

        3: begin
            state <= 0;

            case (config_id)
                VERSION_CHECK: begin
                    out_data <= `VERSION;
                    w_en <= 1;
                end

                DRAM_CPU2FPGA_START_ADDR: begin
                    dram_start_addr[((2 * TOTAL_APPS) - app_id - 1)
                            * DRAM_ADDRESS_WIDTH
                            +: DRAM_ADDRESS_WIDTH] <= data_payload;
                end

                DRAM_CPU2FPGA_STOP_ADDR: begin
                    dram_stop_addr[((2 * TOTAL_APPS) - app_id - 1)
                            * DRAM_ADDRESS_WIDTH
                            +: DRAM_ADDRESS_WIDTH] <= data_payload;
                end

                DRAM_FPGA2CPU_START_ADDR: begin
                    dram_start_addr[(TOTAL_APPS - app_id - 1)
                            * DRAM_ADDRESS_WIDTH
                            +: DRAM_ADDRESS_WIDTH] <= data_payload;
                end

                DRAM_FPGA2CPU_STOP_ADDR: begin
                    dram_stop_addr[(TOTAL_APPS - app_id - 1)
                            * DRAM_ADDRESS_WIDTH
                            +: DRAM_ADDRESS_WIDTH] <= data_payload;
                end

                DRAM_APP_MODE: begin
                    app_mode[app_id * APP_MODE_WIDTH +: APP_MODE_WIDTH]
                            <= data_payload[APP_MODE_WIDTH-1:0];
                end

                DRAM_SET_USECASE: begin
                    app_usecase[app_id * APP_USECASE_WIDTH +: APP_USECASE_WIDTH]
                            <= data_payload[APP_USECASE_WIDTH-1:0];
                end

                DRAM_GET_USECASE: begin
                    out_data <= app_usecase[app_id * APP_USECASE_WIDTH
                            +: APP_USECASE_WIDTH];
                    w_en <= 1;
                end

                default: begin
                    state <= 0;
                end
            endcase
        end
    endcase
end

genvar i;
for (i = 0; i < TOTAL_APPS; i = i + 1) begin
    assign dram_app_mode[((2 * TOTAL_APPS) - i - 1) * APP_MODE_WIDTH
            +: APP_MODE_WIDTH] = app_usecase[i * APP_USECASE_WIDTH]
            ? 0 : app_mode[i * APP_MODE_WIDTH +: APP_MODE_WIDTH];
    assign dram_app_mode[(TOTAL_APPS - i - 1) * APP_MODE_WIDTH
            +: APP_MODE_WIDTH] = app_usecase[(i * APP_USECASE_WIDTH) + 1]
            ? app_mode[i * APP_MODE_WIDTH +: APP_MODE_WIDTH] : 0;
end

endmodule
