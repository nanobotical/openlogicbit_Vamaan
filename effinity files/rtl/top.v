`include "rah_var_defs.vh"

module top (
/* Clocks of MIPI TX and RX parallel interfaces */
    input                       rx_pixel_clk,
    input                       mipi_rx_cal_clk,
    input                       system_clk,
    input                       tx_pixel_clk,
    input                       tx_vga_clk,

/* Signals used by the MIPI RX Interface Designer instance */
    input                       my_mipi_rx_VALID,
    input [3:0]                 my_mipi_rx_HSYNC,
    input [3:0]                 my_mipi_rx_VSYNC,
    input [63:0]                my_mipi_rx_DATA,
    input [5:0]                 my_mipi_rx_TYPE,
    input [1:0]                 my_mipi_rx_VC,
    input [3:0]                 my_mipi_rx_CNT,
    input [17:0]                my_mipi_rx_ERROR,
    input                       my_mipi_rx_ULPS_CLK,
    input [3:0]                 my_mipi_rx_ULPS,

    output                      my_mipi_rx_DPHY_RSTN,
    output                      my_mipi_rx_RSTN,
    output                      my_mipi_rx_CLEAR,
    output [1:0]                my_mipi_rx_LANES,
    output [3:0]                my_mipi_rx_VC_ENA,

/* Signals used by the MIPI TX Interface Designer instance */
    output                      my_mipi_tx_DPHY_RSTN,
    output                      my_mipi_tx_RSTN,
    output                      my_mipi_tx_VALID,
    output                      my_mipi_tx_HSYNC,
    output                      my_mipi_tx_VSYNC,
    output [63:0]               my_mipi_tx_DATA,
    output [5:0]                my_mipi_tx_TYPE,
    output [1:0]                my_mipi_tx_LANES,
    output                      my_mipi_tx_FRAME_MODE,
    output [15:0]               my_mipi_tx_HRES,
    output [1:0]                my_mipi_tx_VC,
    output [3:0]                my_mipi_tx_ULPS_ENTER,
    output [3:0]                my_mipi_tx_ULPS_EXIT,
    output                      my_mipi_tx_ULPS_CLK_ENTER,
    output                      my_mipi_tx_ULPS_CLK_EXIT,
    
/* Connections to the GPIOs */
    input                       uart_rx_pin,
    output                      uart_tx_pin

/* Internal-counter logic analyzer test has no external analyzer inputs. */
);

parameter RAH_PACKET_WIDTH = 48;
parameter ACTIVE_VID_WIDTH = 320;
parameter ACTIVE_VID_HEIGHT = 240;
parameter TOTAL_APPS = `TOTAL_APPS + 1;
parameter DRAM_ADDRESS_WIDTH = 32;
parameter APP_MODE_WIDTH = 2;

/* Rah Decoder definition for multiple Apps */
assign my_mipi_rx_DPHY_RSTN = 1'b1;
assign my_mipi_rx_RSTN = 1'b1;
assign my_mipi_rx_CLEAR = 1'b0;
assign my_mipi_rx_LANES = 2'b11;
assign my_mipi_rx_VC_ENA = 4'b0001;

wire [TOTAL_APPS-1:0] request_data;

wire [TOTAL_APPS-1:0] data_queue_empty;
wire [TOTAL_APPS-1:0] data_queue_almost_empty;
wire [TOTAL_APPS-1:0] rd_error;

wire [(TOTAL_APPS*RAH_PACKET_WIDTH)-1:0] rd_data;
reg [7:0] openlogicbit_rx_reset_sr = 8'hff;
reg [7:0] openlogicbit_tx_reset_sr = 8'hff;

wire openlogicbit_rx_reset_w = |openlogicbit_rx_reset_sr;
wire openlogicbit_tx_reset_w = |openlogicbit_tx_reset_sr;

wire [RAH_PACKET_WIDTH-1:0] aligned_data;
wire end_of_packet;

/* Align the data for the decoding process */
data_aligner #(
    .DATA_WIDTH(RAH_PACKET_WIDTH)
) da (
    .clk            (rx_pixel_clk),

    .mipi_data      (my_mipi_rx_DATA[RAH_PACKET_WIDTH-1:0]),
    .end_of_packet  (end_of_packet),
    .rx_valid       (my_mipi_rx_VALID),

    .aligned_data   (aligned_data)
);

/* Depacketizing the recevied data */
rah_decoder #(
    .TOTAL_APPS(TOTAL_APPS),
    .DATA_WIDTH(RAH_PACKET_WIDTH)
) rd (
    /* rah raw input variables */
    .clk                        (rx_pixel_clk),
    .rst                        (openlogicbit_rx_reset_w),

    .mipi_data                  (aligned_data),
    .mipi_rx_valid              (my_mipi_rx_VALID),

    .rd_clk                     (rx_pixel_clk),
    .request_data               (request_data),

    .end_of_packet              (end_of_packet),
    .data_queue_empty           (data_queue_empty),
    .data_queue_almost_empty    (data_queue_almost_empty),
    .rd_data                    (rd_data),
    .error                      (rd_error)
);

wire [(2*TOTAL_APPS*DRAM_ADDRESS_WIDTH)-1:0] dram_start_addr;
wire [(2*TOTAL_APPS*DRAM_ADDRESS_WIDTH)-1:0] dram_stop_addr;
wire [(2*TOTAL_APPS*APP_MODE_WIDTH)-1:0] dram_app_mode;

/* Send data to processor */
wire [(TOTAL_APPS*RAH_PACKET_WIDTH)-1:0] wr_data;
wire [TOTAL_APPS-1:0] write_apps_data;
wire [TOTAL_APPS-1:0] wr_fifo_full;
wire [TOTAL_APPS-1:0] wr_almost_fifo_full;
wire [TOTAL_APPS-1:0] wr_prog_fifo_full;

/* Rah Version verifier */
rah_meta_app #(
    .RAH_PACKET_WIDTH(RAH_PACKET_WIDTH),
    .TOTAL_APPS(TOTAL_APPS),
    .DRAM_ADDRESS_WIDTH(DRAM_ADDRESS_WIDTH),
    .APP_MODE_WIDTH(APP_MODE_WIDTH)
) rma (
    .clk                (rx_pixel_clk),
    .in_data            (`GET_DATA_RAH(0)),
    .q_empty            (data_queue_empty[0]),

    .request_data       (request_data[0]),
    .w_en               (write_apps_data[0]),
    .out_data           (`SET_DATA_RAH(0)),
    .dram_start_addr    (dram_start_addr),
    .dram_stop_addr     (dram_stop_addr),
    .dram_app_mode      (dram_app_mode)
);

assign uart_tx_pin = 1'b1;

wire vid_gen_clk;
assign vid_gen_clk = tx_vga_clk;

wire mipi_out_rst;
wire mipi_valid;
wire [RAH_PACKET_WIDTH-1:0] mipi_out_data;
wire hsync;
wire vsync;

localparam OLB_TEST_SAMPLE_DEPTH = 65536;
localparam OLB_TEST_SAMPLE_DEPTH_W = 16;
localparam OLB_CMD_IDLE  = 2'd0;
localparam OLB_CMD_WAIT0 = 2'd1;
localparam OLB_CMD_WAIT1 = 2'd2;
localparam OLB_CMD_WRITE = 2'd3;

reg openlogicbit_request_data = 1'b0;
reg [1:0] openlogicbit_cmd_bridge_state = OLB_CMD_IDLE;
wire openlogicbit_app_request_data;
reg [RAH_PACKET_WIDTH-1:0] openlogicbit_app_cmd_frame = {RAH_PACKET_WIDTH{1'b0}};
reg openlogicbit_app_cmd_valid = 1'b0;
reg [RAH_PACKET_WIDTH-1:0] openlogicbit_cmd_rx_payload = {RAH_PACKET_WIDTH{1'b0}};
reg openlogicbit_cmd_req_rx = 1'b0;
reg [2:0] openlogicbit_cmd_ack_rx_sync = 3'b000;
reg [2:0] openlogicbit_cmd_req_sys_sync = 3'b000;
reg openlogicbit_cmd_req_sys_seen = 1'b0;
reg openlogicbit_cmd_ack_sys = 1'b0;
wire openlogicbit_cmd_pending_rx =
    openlogicbit_cmd_req_rx ^ openlogicbit_cmd_ack_rx_sync[2];

wire [RAH_PACKET_WIDTH-1:0] openlogicbit_resp_frame;
wire openlogicbit_send_data;
wire openlogicbit_resp_fifo_backpressure;
wire openlogicbit_rah_fifo_backpressure;
reg openlogicbit_resp_send = 1'b0;
reg [RAH_PACKET_WIDTH-1:0] openlogicbit_resp_to_rah = {RAH_PACKET_WIDTH{1'b0}};
reg [RAH_PACKET_WIDTH-1:0] openlogicbit_resp_sys_payload = {RAH_PACKET_WIDTH{1'b0}};
reg [RAH_PACKET_WIDTH-1:0] openlogicbit_resp_rx_payload = {RAH_PACKET_WIDTH{1'b0}};
reg openlogicbit_resp_req_sys = 1'b0;
reg [2:0] openlogicbit_resp_ack_sys_sync = 3'b000;
reg [2:0] openlogicbit_resp_req_rx_sync = 3'b000;
reg openlogicbit_resp_req_rx_seen = 1'b0;
reg openlogicbit_resp_ack_rx = 1'b0;
reg openlogicbit_resp_rx_valid = 1'b0;
wire openlogicbit_resp_pending_sys =
    openlogicbit_resp_req_sys ^ openlogicbit_resp_ack_sys_sync[2];
reg counter_tick_q = 1'b0;
reg [7:0] internal_counter_q = 8'd0;
reg [7:0] openlogicbit_sys_reset_sr = 8'hff;

wire openlogicbit_sys_reset_w = |openlogicbit_sys_reset_sr;

assign openlogicbit_resp_fifo_backpressure =
    openlogicbit_resp_pending_sys | openlogicbit_send_data;
assign openlogicbit_rah_fifo_backpressure =
    wr_fifo_full[`OPENLOGICBIT] |
    wr_almost_fifo_full[`OPENLOGICBIT] |
    wr_prog_fifo_full[`OPENLOGICBIT];

rah_encoder #(
    .TOTAL_APPS(TOTAL_APPS),
    .WIDTH(ACTIVE_VID_WIDTH),
    .HEIGHT(ACTIVE_VID_HEIGHT),
    .DATA_WIDTH(RAH_PACKET_WIDTH)
) re (
    .clk                    (tx_pixel_clk),
    .rst                    (openlogicbit_tx_reset_w),
    .vid_gen_clk            (vid_gen_clk),

    .send_data              (write_apps_data),
    .wr_clk                 (rx_pixel_clk),
    .wr_data                (wr_data),

    .wr_fifo_full           (wr_fifo_full),
    .wr_almost_fifo_full    (wr_almost_fifo_full),
    .wr_prog_fifo_full      (wr_prog_fifo_full),

    .mipi_rst               (mipi_out_rst),
    .mipi_valid             (mipi_valid),
    .mipi_data              (mipi_out_data),
    .hsync_patgen           (hsync),
    .vsync_patgen           (vsync)
);

always @(posedge rx_pixel_clk)
begin
    openlogicbit_rx_reset_sr <= {openlogicbit_rx_reset_sr[6:0], 1'b0};
    openlogicbit_cmd_ack_rx_sync <= {
        openlogicbit_cmd_ack_rx_sync[1:0],
        openlogicbit_cmd_ack_sys
    };
    openlogicbit_resp_req_rx_sync <= {
        openlogicbit_resp_req_rx_sync[1:0],
        openlogicbit_resp_req_sys
    };

    if (openlogicbit_rx_reset_w)
    begin
        openlogicbit_request_data      <= 1'b0;
        openlogicbit_cmd_bridge_state  <= OLB_CMD_IDLE;
        openlogicbit_cmd_rx_payload    <= {RAH_PACKET_WIDTH{1'b0}};
        openlogicbit_cmd_req_rx        <= 1'b0;
        openlogicbit_cmd_ack_rx_sync   <= 3'b000;
        openlogicbit_resp_req_rx_sync  <= 3'b000;
        openlogicbit_resp_req_rx_seen  <= 1'b0;
        openlogicbit_resp_ack_rx       <= 1'b0;
        openlogicbit_resp_rx_valid     <= 1'b0;
        openlogicbit_resp_rx_payload   <= {RAH_PACKET_WIDTH{1'b0}};
        openlogicbit_resp_send         <= 1'b0;
        openlogicbit_resp_to_rah       <= {RAH_PACKET_WIDTH{1'b0}};
    end
    else
    begin
        openlogicbit_request_data <= 1'b0;
        openlogicbit_resp_send    <= 1'b0;

        if (openlogicbit_resp_req_rx_sync[2] != openlogicbit_resp_req_rx_seen &&
            !openlogicbit_resp_rx_valid)
        begin
            openlogicbit_resp_rx_payload  <= openlogicbit_resp_sys_payload;
            openlogicbit_resp_rx_valid    <= 1'b1;
            openlogicbit_resp_req_rx_seen <= openlogicbit_resp_req_rx_sync[2];
        end

        if (openlogicbit_resp_rx_valid && !openlogicbit_rah_fifo_backpressure)
        begin
            openlogicbit_resp_to_rah  <= openlogicbit_resp_rx_payload;
            openlogicbit_resp_send    <= 1'b1;
            openlogicbit_resp_rx_valid <= 1'b0;
            openlogicbit_resp_ack_rx  <= openlogicbit_resp_req_rx_seen;
        end

        case (openlogicbit_cmd_bridge_state)
        OLB_CMD_IDLE:
        begin
            if (!data_queue_empty[`OPENLOGICBIT] && !openlogicbit_cmd_pending_rx)
            begin
                openlogicbit_request_data     <= 1'b1;
                openlogicbit_cmd_bridge_state <= OLB_CMD_WAIT0;
            end
        end

        OLB_CMD_WAIT0:
            openlogicbit_cmd_bridge_state <= OLB_CMD_WAIT1;

        OLB_CMD_WAIT1:
            openlogicbit_cmd_bridge_state <= OLB_CMD_WRITE;

        OLB_CMD_WRITE:
        begin
            openlogicbit_cmd_rx_payload   <= `GET_DATA_RAH(`OPENLOGICBIT);
            openlogicbit_cmd_req_rx       <= ~openlogicbit_cmd_req_rx;
            openlogicbit_cmd_bridge_state <= OLB_CMD_IDLE;
        end

        default:
            openlogicbit_cmd_bridge_state <= OLB_CMD_IDLE;
        endcase
    end
end

assign request_data[`OPENLOGICBIT] = openlogicbit_request_data;

always @(posedge tx_pixel_clk)
begin
    openlogicbit_tx_reset_sr <= {openlogicbit_tx_reset_sr[6:0], 1'b0};
end

always @(posedge system_clk)
begin
    openlogicbit_sys_reset_sr <= {openlogicbit_sys_reset_sr[6:0], 1'b0};

    if (openlogicbit_sys_reset_w)
    begin
        counter_tick_q      <= 1'b0;
        internal_counter_q  <= 8'd0;
    end
    else
    begin
        counter_tick_q <= ~counter_tick_q;
        if (counter_tick_q)
            internal_counter_q <= internal_counter_q + 8'd1;
    end
end

always @(posedge system_clk)
begin
    openlogicbit_cmd_req_sys_sync <= {
        openlogicbit_cmd_req_sys_sync[1:0],
        openlogicbit_cmd_req_rx
    };
    openlogicbit_resp_ack_sys_sync <= {
        openlogicbit_resp_ack_sys_sync[1:0],
        openlogicbit_resp_ack_rx
    };

    if (openlogicbit_sys_reset_w)
    begin
        openlogicbit_cmd_req_sys_sync  <= 3'b000;
        openlogicbit_cmd_req_sys_seen  <= 1'b0;
        openlogicbit_cmd_ack_sys       <= 1'b0;
        openlogicbit_app_cmd_frame     <= {RAH_PACKET_WIDTH{1'b0}};
        openlogicbit_app_cmd_valid     <= 1'b0;
        openlogicbit_resp_ack_sys_sync <= 3'b000;
        openlogicbit_resp_sys_payload  <= {RAH_PACKET_WIDTH{1'b0}};
        openlogicbit_resp_req_sys      <= 1'b0;
    end
    else
    begin
        if (openlogicbit_cmd_req_sys_sync[2] != openlogicbit_cmd_req_sys_seen &&
            !openlogicbit_app_cmd_valid)
        begin
            openlogicbit_app_cmd_frame    <= openlogicbit_cmd_rx_payload;
            openlogicbit_app_cmd_valid    <= 1'b1;
            openlogicbit_cmd_req_sys_seen <= openlogicbit_cmd_req_sys_sync[2];
        end

        if (openlogicbit_app_request_data && openlogicbit_app_cmd_valid)
        begin
            openlogicbit_app_cmd_valid <= 1'b0;
            openlogicbit_cmd_ack_sys   <= openlogicbit_cmd_req_sys_seen;
        end

        if (openlogicbit_send_data && !openlogicbit_resp_pending_sys)
        begin
            openlogicbit_resp_sys_payload <= openlogicbit_resp_frame;
            openlogicbit_resp_req_sys     <= ~openlogicbit_resp_req_sys;
        end
    end
end

openlogicbit_rah_app #(
    .RAH_PACKET_WIDTH(RAH_PACKET_WIDTH),
    .SAMPLE_DEPTH(OLB_TEST_SAMPLE_DEPTH),
    .SAMPLE_DEPTH_W(OLB_TEST_SAMPLE_DEPTH_W)
) u_openlogicbit (
    .clk                    (system_clk),
    .rst                    (openlogicbit_sys_reset_w),
    .data_queue_empty       (!openlogicbit_app_cmd_valid),
    .data_queue_almost_empty(!openlogicbit_app_cmd_valid),
    .data_frame             (openlogicbit_app_cmd_frame),
    .request_data           (openlogicbit_app_request_data),
    .wr_fifo_full           (openlogicbit_resp_fifo_backpressure),
    .resp_frame             (openlogicbit_resp_frame),
    .send_data              (openlogicbit_send_data),
    .sample_i               (internal_counter_q)
);

assign `SET_DATA_RAH(`OPENLOGICBIT) = openlogicbit_resp_to_rah;
assign write_apps_data[`OPENLOGICBIT] = openlogicbit_resp_send;

assign my_mipi_tx_DPHY_RSTN = 1'b1;
assign my_mipi_tx_RSTN = 1'b1;
assign my_mipi_tx_VALID = mipi_valid;
assign my_mipi_tx_HSYNC = hsync;
assign my_mipi_tx_VSYNC = vsync;
assign my_mipi_tx_DATA = mipi_out_data;
assign my_mipi_tx_TYPE = 6'h24;
assign my_mipi_tx_LANES = 2'b11;
assign my_mipi_tx_FRAME_MODE = 1'b0;
assign my_mipi_tx_HRES = ACTIVE_VID_WIDTH;
assign my_mipi_tx_VC = 2'b00;
assign my_mipi_tx_ULPS_ENTER = 4'b0000;
assign my_mipi_tx_ULPS_EXIT = 4'b0000;
assign my_mipi_tx_ULPS_CLK_ENTER = 1'b0;
assign my_mipi_tx_ULPS_CLK_EXIT = 1'b0;

endmodule
