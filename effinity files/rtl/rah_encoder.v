/* encode the mipi frame to send to processor */
module rah_encoder #(
    parameter APP_ID_WIDTH = 8,
    parameter DATA_LEN_WIDTH = 32,
    parameter DATA_WIDTH_BYTES = 6,
    parameter DATA_WIDTH = DATA_WIDTH_BYTES * 8,
    parameter FIFO_ADD_WIDTH = 9,
    parameter TOTAL_APPS = 1,
    parameter MAX_FRAMES_AT_ONCE = 64,
    parameter WAIT_FRAMES = 3,
    parameter WIDTH = 320,
    parameter HEIGHT = 240,
    parameter HALF_PIXELS = (HEIGHT * WIDTH) >> 1,
    parameter syncPulse_h = 32,
    parameter backPorch_h = 80,
    parameter activeVideo_h = WIDTH,
    parameter frontPorch_h = 48,
    parameter syncPulse_v = 4,
    parameter backPorch_v = 41,
    parameter activeVideo_v = HEIGHT,
    parameter frontPorch_v = 3
) (
    input                                   clk,
    input                                   rst,
    input                                   vid_gen_clk,

    input [TOTAL_APPS-1:0]                  send_data,
    input                                   wr_clk,
    input [(TOTAL_APPS*DATA_WIDTH)-1:0]     wr_data,

    output [TOTAL_APPS-1:0]                 wr_fifo_full,
    output [TOTAL_APPS-1:0]                 wr_almost_fifo_full,
    output [TOTAL_APPS-1:0]                 wr_prog_fifo_full,

    output reg                              mipi_rst = 1,
    output                                  mipi_valid,
    output [DATA_WIDTH-1:0]                 mipi_data,
    output                                  hsync_patgen,
    output                                  vsync_patgen
);

/* controller definitions */
localparam SOF = 48'hEA_FF_99_DE_AD_FF,
    EOF = 48'hEA_FF_99_DE_AD_AA;

/* state machine definition */
localparam IDLE = 0,
    WAIT_ACTIVE_STATE = 2,
    SEND_SOF = 3,
    SEND_METADATA = 4,
    SEND_PAYLOAD = 5,
    SEND_EOF = 6,
    WAIT_NEXT_FRAME = 7,
    CLEANUP = 8;

reg [3:0] state = 0;
reg [7:0] uart_payload = 0;
reg [DATA_WIDTH-1:0] frame_data = 0;

reg [1:0] wait_cnt = 0;
reg active_frame = 0;
reg curr_active_frame = 0;

reg [TOTAL_APPS-1:0] fifo_re = 0;
reg read_done = 0;
reg [FIFO_ADD_WIDTH-1:0] cnt = 0;
reg [DATA_LEN_WIDTH-1:0] data_len = 0;
reg prev_valid_frame = 0;
reg [APP_ID_WIDTH-1:0] app_id;
reg [31:0] pixel_count = 0;
reg [$clog2(MAX_FRAMES_AT_ONCE)-1:0] frame_count = 0;
reg prev_vsync = 1;
reg is_busy = 0;

wire [APP_ID_WIDTH-1:0] id;
wire [TOTAL_APPS-1:0] data_queue_empty;
wire [TOTAL_APPS-1:0] data_queue_almost_empty;
wire data_present;
wire [31:0] rem_pixel_count;
wire [(TOTAL_APPS*FIFO_ADD_WIDTH)-1:0] wr_count;

assign rem_pixel_count = HALF_PIXELS - pixel_count;

wire [FIFO_ADD_WIDTH-1:0] data_count;
assign data_count = wr_count[id * FIFO_ADD_WIDTH +: FIFO_ADD_WIDTH];

/* Video gen definition */
wire valid_frame;
wire vf;
wire pre_valid_h_patgen;

wire [(TOTAL_APPS*DATA_WIDTH)-1:0] rd_data;

video_gen #(
    .syncPulse_h    (syncPulse_h),
    .backPorch_h    (backPorch_h),
    .activeVideo_h  (activeVideo_h),
    .frontPorch_h   (frontPorch_h),
    .syncPulse_v    (syncPulse_v),
    .backPorch_v    (backPorch_v),
    .activeVideo_v  (activeVideo_v),
    .frontPorch_v   (frontPorch_v)
) patgen (
    .rst                (mipi_rst),
    .clk                (vid_gen_clk),
    .video_valid_h_o    (mipi_valid),
    .pre_video_valid_h_o(pre_valid_h_patgen),
    .video_hsync_o      (hsync_patgen),
    .video_vsync_o      (vsync_patgen),
    .valid_frame        (vf)
);

always @(posedge clk) begin
    if (rst) begin
        active_frame <= 1'b0;
        curr_active_frame <= 1'b0;
        prev_vsync <= 1'b1;
        frame_count <= 0;
    end else begin
        active_frame <= pre_valid_h_patgen;
        curr_active_frame <= active_frame;
        prev_vsync <= vsync_patgen;

        if (mipi_rst) begin
            frame_count <= 0;
        end else if (prev_vsync & ~vsync_patgen) begin
            frame_count <= frame_count + 1;
        end
    end
end

always @(posedge vid_gen_clk) begin
    prev_valid_frame <= vf;
end

assign valid_frame = prev_valid_frame | vf;

genvar i;
generate
    for (i = 0; i < TOTAL_APPS; i = i + 1) begin: FIFO_BLOCKS_EN

        wire [DATA_WIDTH-1:0] middle_rd_data;
        wire q_empty;
        wire q_almost_empty;
        wire full_almost;

        reg rd_en = 0;
        reg wr_en = 0;
        reg [DATA_WIDTH-1:0] middle_wr_data = 0;
        reg delayed_rd_en = 0;


        async_fifo middle_fifo (
            .a_rst_i        (rst),
            .wr_clk_i       (wr_clk),
            .wr_en_i        (send_data[i]),
            .wdata          (wr_data[i * DATA_WIDTH +: DATA_WIDTH]),
            .rd_clk_i       (clk),
            .rd_en_i        (rd_en),
            .rdata          (middle_rd_data),
            .full_o         (wr_fifo_full[i]),
            .prog_full_o    (wr_prog_fifo_full[i]),
            .almost_full_o  (wr_almost_fifo_full[i]),
            .empty_o        (q_empty),
            .almost_empty_o (q_almost_empty)
        );

        always @(posedge clk) begin
            if (rst) begin
                delayed_rd_en <= 1'b0;
                wr_en <= 1'b0;
                middle_wr_data <= {DATA_WIDTH{1'b0}};
                rd_en <= 1'b0;
            end else begin
                delayed_rd_en <= rd_en;
                wr_en <= delayed_rd_en;
                middle_wr_data <= middle_rd_data;

                if (full_almost | (rd_en & q_almost_empty)) rd_en <= 0;
                else if (~q_empty) rd_en <= 1;
            end
        end

        synchronous_fifo fe (
            .a_rst_i        (rst),
            .clk_i          (clk),
            .wr_en_i        (wr_en),
            .wdata          (middle_wr_data),
            .rd_en_i        (fifo_re[i]),
            .rdata          (rd_data[i * DATA_WIDTH +: DATA_WIDTH]),
            .prog_full_o    (full_almost),
            .empty_o        (data_queue_empty[i]),
            .almost_empty_o (data_queue_almost_empty[i]),
            .datacount_o    (wr_count[i * FIFO_ADD_WIDTH +: FIFO_ADD_WIDTH])
        );
    end
endgenerate

rrq #(
    .TOTAL_APPS(TOTAL_APPS),
    .FIFO_ADD_WIDTH(FIFO_ADD_WIDTH)
) round_robin_q (
    .clk                (clk),
    .data_queue_empty   (data_queue_empty),
    .read_done          (read_done),
    .is_busy            (is_busy),
    .read_queue         (data_present),
    .app_id             (id)
);

always @(posedge clk) begin
    if (rst) begin
        state <= IDLE;
        frame_data <= {DATA_WIDTH{1'b0}};
        fifo_re <= {TOTAL_APPS{1'b0}};
        read_done <= 1'b0;
        cnt <= {FIFO_ADD_WIDTH{1'b0}};
        data_len <= {DATA_LEN_WIDTH{1'b0}};
        app_id <= {APP_ID_WIDTH{1'b0}};
        pixel_count <= 32'd0;
        is_busy <= 1'b0;
        mipi_rst <= 1'b1;
    end else begin
    case (state)
        IDLE: begin
            if (data_present & (data_count > 0)) begin
                state <= WAIT_ACTIVE_STATE;
                mipi_rst <= 0;
                app_id <= id;
                is_busy <= 1;
            end
        end

        WAIT_ACTIVE_STATE: begin
            pixel_count <= 0;

            if (active_frame) begin
                state <= SEND_SOF;
                fifo_re[app_id] <= 0;
                read_done <= 0;
            end else if (pre_valid_h_patgen) begin
                fifo_re[app_id] <= 1;
                read_done <= 1;

                /*
                 * Here as of the efinix IP write counter automatically
                 * decrements with after doing read enable, so by
                 * default write counter is my data count.
                 */
                data_len <= data_count;
            end else begin
                fifo_re[app_id] <= 0;
            end
        end

        SEND_SOF: begin
            fifo_re[app_id] <= 0;
            read_done <= 0;

            if (curr_active_frame) begin
                frame_data <= SOF;
                state <= SEND_METADATA;
                cnt <= data_len[FIFO_ADD_WIDTH-1:0];
                pixel_count <= pixel_count + 1;
            end else begin
                frame_data <= 0;
            end
        end

        SEND_METADATA: begin
            if (curr_active_frame) begin
                pixel_count <= pixel_count + 1;
                frame_data <= {
                    app_id + {{(APP_ID_WIDTH-2){1'b0}}, 2'd3},
                    data_len,
                    2'b00,
                    frame_count
                };

                if ((data_len > 1) & active_frame) fifo_re[app_id] <= 1;

                state <= SEND_PAYLOAD;
            end
        end

        SEND_PAYLOAD: begin
            if (curr_active_frame) begin
                frame_data <= rd_data[app_id * DATA_WIDTH +: DATA_WIDTH];
                pixel_count <= pixel_count + 1;
                cnt <= cnt - {{(FIFO_ADD_WIDTH-1){1'b0}}, 1'b1};

                if (cnt <= 1) begin
                    state <= SEND_EOF;
                    is_busy <= 0;
                end else if (cnt == 2) begin
                    fifo_re[app_id] <= 0;
                    is_busy <= 0;
                end else if (active_frame) begin
                    fifo_re[app_id] <= 1;
                end else begin
                    fifo_re[app_id] <= 0;
                end
            end else if (active_frame & (cnt >= 2)) begin
                fifo_re[app_id] <= 1;
                is_busy <= (cnt > 2);
            end else begin
                fifo_re[app_id] <= 0;
            end
        end

        SEND_EOF: begin
            if (curr_active_frame) begin
                frame_data <= EOF;
                pixel_count <= pixel_count + 1;

                if (data_present & ~&data_queue_empty) begin
                    is_busy <= 1;
                    app_id <= id;
                    read_done <= 1;
                    data_len <= data_count;

                    if (data_count >= (rem_pixel_count - 5)
                            | (rem_pixel_count < 5)) begin
                        state <= WAIT_NEXT_FRAME;
                        fifo_re[id] <= 0;
                    end else begin
                        state <= SEND_SOF;
                        fifo_re[id] <= 1;
                    end
                end else begin
                    state <= CLEANUP;
                end
            end else begin
                fifo_re[app_id] <= 0;
                frame_data <= 0;
            end
        end

        WAIT_NEXT_FRAME: begin
            read_done <= 0;
            frame_data <= 0;

            pixel_count <= (pixel_count == (((HEIGHT * WIDTH) >> 1) - 1)) ? 0
                    : pixel_count + 1;

            if (~curr_active_frame & (data_count < (rem_pixel_count - 5))) begin
                state <= WAIT_ACTIVE_STATE;
            end
        end

        CLEANUP: begin
            frame_data <= 0;

            if (valid_frame) begin
                state <= IDLE;
                mipi_rst <= 1;
            end else if (data_present & valid_frame) begin
                state <= WAIT_ACTIVE_STATE;
                app_id <= id;
            end
        end

        default: begin
            state <= IDLE;
        end
    endcase
    end
end

generate
    for (i = 0; i < DATA_WIDTH_BYTES; i = i + 1) begin
        assign mipi_data[((DATA_WIDTH_BYTES - i) * 8) - 1 -: 8] =
            frame_data[i * 8 +: 8];
    end
endgenerate

endmodule
