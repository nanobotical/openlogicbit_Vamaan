module data_path_interface (
    /* Clock Signal */
    input                                           clk,
    input [(NUM_FIFO * PATH_SEL_WIDTH) - 1 : 0]     path_select,

    /* Rah Decoder interface signals */
    input [TOTAL_APPS - 1 : 0]                      rah_dec_async_empty,
    input [TOTAL_APPS - 1 : 0]                      rah_dec_async_a_empty,
    output [TOTAL_APPS - 1 : 0]                     rah_dec_async_rd_en,
    input [(TOTAL_APPS * RAH_PACKET_WIDTH) - 1 : 0] rah_dec_async_rd_data,

    /* DRAM_Interface Signals */
    input [(NUM_FIFO - 1) : 0]                      buffer_rd_en,
    output [(NUM_FIFO - 1) : 0]                     buffer_empty,
    output [(NUM_FIFO - 1) : 0]                     buffer_a_empty,
    output [(NUM_FIFO * RAH_PACKET_WIDTH) - 1 : 0]  buffer_rd_data,
    input [NUM_FIFO - 1 : 0]                        ddr_fifo_empty,
    input [NUM_FIFO - 1 : 0]                        ddr_fifo_a_empty,
    output [NUM_FIFO - 1 : 0]                       ddr_fifo_rd_en,
    input [(NUM_FIFO * RAH_PACKET_WIDTH)-1:0]       ddr_fifo_rd_data,

    /* WR_APP_FIFO Interface signals */
    input [TOTAL_APPS - 1 : 0]                      wr_app_fifo_rd_clk,
    output [TOTAL_APPS - 1 : 0]                     wr_app_fifo_empty,
    output [TOTAL_APPS - 1 : 0]                     wr_app_fifo_a_empty,
    input [TOTAL_APPS - 1 : 0]                      wr_app_fifo_rd_en,
    output [(TOTAL_APPS * RAH_PACKET_WIDTH)- 1 : 0] wr_app_fifo_rd_data,

    /* RD_APP_FIFO Interface signals */
    input [TOTAL_APPS - 1 : 0]                      rd_app_fifo_wr_clk,
    output [TOTAL_APPS - 1 : 0]                     rd_app_fifo_prog_full,
    input [TOTAL_APPS - 1 : 0]                      rd_app_fifo_wr_en,
    input [(TOTAL_APPS * RAH_PACKET_WIDTH) - 1 : 0] rd_app_fifo_wr_data,

    /* Rah Encoder interface signals */
    input [TOTAL_APPS - 1 : 0]                      rah_enc_async_prog_full,
    output [TOTAL_APPS - 1 : 0]                     rah_enc_async_wr_en,
    output [(TOTAL_APPS * RAH_PACKET_WIDTH)- 1 : 0] rah_enc_async_wr_data
);

/* Parameters Declaration */
parameter RAH_PACKET_WIDTH  = 48;
parameter TOTAL_APPS        = 1;
parameter RAH_ADDR_WIDTH    = 9;
parameter THRESHOLD_VALUE   = 127;
parameter NUM_FIFO          = 2;
parameter PATH_SEL_WIDTH    = 2;

/* Rah_decoder async to sync fifo signals */
wire [TOTAL_APPS - 1 : 0] rah_dec_sync_empty;
wire [TOTAL_APPS - 1 : 0] rah_dec_sync_a_empty;
wire [TOTAL_APPS - 1 : 0] rah_dec_sync_rd_en;
wire [(TOTAL_APPS * RAH_PACKET_WIDTH) - 1 : 0] rah_dec_sync_rd_data;
wire [(TOTAL_APPS * RAH_ADDR_WIDTH)-1:0] rah_dec_sync_data_cnt;

/* WR_APP_FIFO Interface signals */
wire [TOTAL_APPS - 1 : 0] wr_app_fifo_prog_full;
wire [TOTAL_APPS - 1 : 0] wr_app_fifo_wr_en;
wire [(TOTAL_APPS * RAH_PACKET_WIDTH) - 1 : 0] wr_app_fifo_wr_data;

/* RD_APP_FIFO Interface signals */
wire [TOTAL_APPS - 1 : 0] rd_app_fifo_empty;
wire [TOTAL_APPS - 1 : 0] rd_app_fifo_a_empty;
wire [TOTAL_APPS - 1 : 0] rd_app_fifo_rd_en;
wire [(TOTAL_APPS * RAH_PACKET_WIDTH) - 1 : 0] rd_app_fifo_rd_data;

/* RD_APP_FIFO async to sync fifo signals */
wire [TOTAL_APPS - 1 : 0] rd_app_sync_empty;
wire [TOTAL_APPS - 1 : 0] rd_app_sync_a_empty;
wire [TOTAL_APPS - 1 : 0] rd_app_sync_rd_en;
wire [(TOTAL_APPS * RAH_PACKET_WIDTH) - 1 : 0] rd_app_sync_rd_data;
wire [(TOTAL_APPS * RAH_ADDR_WIDTH)-1:0] rd_app_sync_data_cnt;

genvar i;
generate
    for (i = 1; i < TOTAL_APPS; i = i + 1) begin
        async_to_sync #(
            .DATA_WIDTH            (RAH_PACKET_WIDTH),
            .ADDR_WIDTH            (9),
            .PROG_FULL             (500)
        ) RAH_DEC_2_SYNC_FIFO (
            .clk                   (clk),
            .rst                   (1'b0),
            .async_fifo_empty      (rah_dec_async_empty[i]),
            .async_fifo_a_empty    (rah_dec_async_a_empty[i]),
            .async_fifo_rd_data    (rah_dec_async_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .async_fifo_rd_en      (rah_dec_async_rd_en[i]),
            .sync_fifo_rd_en       (rah_dec_sync_rd_en[i]),
            .sync_fifo_rd_data     (rah_dec_sync_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .sync_fifo_empty       (rah_dec_sync_empty[i]),
            .sync_fifo_a_empty     (rah_dec_sync_a_empty[i]),
            .sync_fifo_data_cnt    (rah_dec_sync_data_cnt[(RAH_ADDR_WIDTH * i)
                                +: RAH_ADDR_WIDTH])
        );

        rah2app_interface #(
            .RAH_DATA_WIDTH        (RAH_PACKET_WIDTH),
            .FIFO_ADD_WIDTH        (RAH_ADDR_WIDTH),
            .THRESHOLD_CNT         (THRESHOLD_VALUE)
        ) RAH_TO_WR_APP (
            .clk                   (clk),
            .rst                   (1'b0),
            .path_select           (path_select[(PATH_SEL_WIDTH *
                                (NUM_FIFO - i)) - 1 -: PATH_SEL_WIDTH]),
            .rah_fifo_empty        (rah_dec_sync_empty[i]),
            .rah_fifo_a_empty      (rah_dec_sync_a_empty[i]),
            .rah_fifo_data_cnt     (rah_dec_sync_data_cnt[(RAH_ADDR_WIDTH * i)
                                +: RAH_ADDR_WIDTH]),
            .rah_fifo_rd_data      (rah_dec_sync_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .rah_fifo_rd_en        (rah_dec_sync_rd_en[i]),
            .buffer_rd_en          (buffer_rd_en[(NUM_FIFO - i) - 1]),
            .buffer_empty          (buffer_empty[(NUM_FIFO - i) - 1]),
            .buffer_a_empty        (buffer_a_empty[(NUM_FIFO - i) - 1]),
            .buffer_rd_data        (buffer_rd_data[(RAH_PACKET_WIDTH *
                                (NUM_FIFO - i)) - 1 -: RAH_PACKET_WIDTH]),
            .dram_fifo_empty       (ddr_fifo_empty[(NUM_FIFO - i) - 1]),
            .dram_fifo_a_empty     (ddr_fifo_a_empty[(NUM_FIFO - i) - 1]),
            .dram_fifo_rd_data     (ddr_fifo_rd_data[(RAH_PACKET_WIDTH *
                                (NUM_FIFO - i)) - 1 -: RAH_PACKET_WIDTH]),
            .dram_fifo_rd_en       (ddr_fifo_rd_en[(NUM_FIFO - i) - 1]),
            .bridge_fifo_prog_full (wr_app_fifo_prog_full[i]),
            .bridge_fifo_wr_en     (wr_app_fifo_wr_en[i]),
            .bridge_fifo_wr_data   (wr_app_fifo_wr_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH])
        );

        async_fifo WR_APP_FIFO(
            .prog_full_o           (wr_app_fifo_prog_full[i]),
            .full_o                (),
            .empty_o               (wr_app_fifo_empty[i]),
            .almost_empty_o        (wr_app_fifo_a_empty[i]),
            .wr_clk_i              (clk),
            .rd_clk_i              (wr_app_fifo_rd_clk[i]),
            .wr_en_i               (wr_app_fifo_wr_en[i]),
            .rd_en_i               (wr_app_fifo_rd_en[i]),
            .wdata                 (wr_app_fifo_wr_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .rdata                 (wr_app_fifo_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .a_rst_i               (1'b0),
            .wr_datacount_o        (),
            .rd_datacount_o        ()
        );

        async_fifo RD_APP_FIFO(
            .prog_full_o           (rd_app_fifo_prog_full[i]),
            .full_o                (),
            .empty_o               (rd_app_fifo_empty[i]),
            .almost_empty_o        (rd_app_fifo_a_empty[i]),
            .wr_clk_i              (rd_app_fifo_wr_clk[i]),
            .rd_clk_i              (clk),
            .wr_en_i               (rd_app_fifo_wr_en[i]),
            .rd_en_i               (rd_app_fifo_rd_en[i]),
            .wdata                 (rd_app_fifo_wr_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .rdata                 (rd_app_fifo_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .a_rst_i               (1'b0),
            .wr_datacount_o        (),
            .rd_datacount_o        ()
        );

        async_to_sync #(
            .DATA_WIDTH            (RAH_PACKET_WIDTH),
            .ADDR_WIDTH            (9),
            .PROG_FULL             (500)
        ) RD_APP_ASYNC_2_SYNC (
            .clk                   (clk),
            .rst                   (1'b0),
            .async_fifo_empty      (rd_app_fifo_empty[i]),
            .async_fifo_a_empty    (rd_app_fifo_a_empty[i]),
            .async_fifo_rd_data    (rd_app_fifo_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .async_fifo_rd_en      (rd_app_fifo_rd_en[i]),
            .sync_fifo_rd_en       (rd_app_sync_rd_en[i]),
            .sync_fifo_rd_data     (rd_app_sync_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .sync_fifo_empty       (rd_app_sync_empty[i]),
            .sync_fifo_a_empty     (rd_app_sync_a_empty[i]),
            .sync_fifo_data_cnt    (rd_app_sync_data_cnt[(RAH_ADDR_WIDTH * i)
                                +: RAH_ADDR_WIDTH])
        );

        rah2app_interface #(
            .RAH_DATA_WIDTH        (RAH_PACKET_WIDTH),
            .FIFO_ADD_WIDTH        (RAH_ADDR_WIDTH),
            .THRESHOLD_CNT         (THRESHOLD_VALUE)
        ) RD_APP_SYNC_2_RAH_EN (
            .clk                   (clk),
            .rst                   (1'b0),
            .path_select           (path_select[(PATH_SEL_WIDTH *
                                (TOTAL_APPS - i)) - 1 -: PATH_SEL_WIDTH]),
            .rah_fifo_empty        (rd_app_sync_empty[i]),
            .rah_fifo_a_empty      (rd_app_sync_a_empty[i]),
            .rah_fifo_data_cnt     (rd_app_sync_data_cnt[(RAH_ADDR_WIDTH * i)
                                +: RAH_ADDR_WIDTH]),
            .rah_fifo_rd_data      (rd_app_sync_rd_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH]),
            .rah_fifo_rd_en        (rd_app_sync_rd_en[i]),
            .buffer_rd_en          (buffer_rd_en[(TOTAL_APPS - i) - 1]),
            .buffer_empty          (buffer_empty[(TOTAL_APPS - i) - 1]),
            .buffer_a_empty        (buffer_a_empty[(TOTAL_APPS - i) - 1]),
            .buffer_rd_data        (buffer_rd_data[(RAH_PACKET_WIDTH *
                                (TOTAL_APPS - i))- 1 -: RAH_PACKET_WIDTH]),
            .dram_fifo_empty       (ddr_fifo_empty[(TOTAL_APPS - i) - 1]),
            .dram_fifo_a_empty     (ddr_fifo_a_empty[(TOTAL_APPS - i) - 1]),
            .dram_fifo_rd_data     (ddr_fifo_rd_data[(RAH_PACKET_WIDTH *
                                (TOTAL_APPS - i))- 1 -: RAH_PACKET_WIDTH]),
            .dram_fifo_rd_en       (ddr_fifo_rd_en[(TOTAL_APPS - i) - 1]),
            .bridge_fifo_prog_full (rah_enc_async_prog_full[i]),
            .bridge_fifo_wr_en     (rah_enc_async_wr_en[i]),
            .bridge_fifo_wr_data   (rah_enc_async_wr_data[(RAH_PACKET_WIDTH * i)
                                +: RAH_PACKET_WIDTH])
        );
    end
endgenerate

endmodule