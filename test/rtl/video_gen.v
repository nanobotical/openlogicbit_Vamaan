/*
 * generate video for the MIPI transfer
 */
module video_gen (
    input               rst,
    input               clk,
    output reg          video_hsync_o,
    output reg          video_hsync_o_2,
    output reg          video_vsync_o,
    output reg          video_valid_h_o,
    output              pre_video_valid_h_o,
    output reg          video_valid_h_o_2,
    output reg          video_valid_v_o,
    output              valid_frame,
    output reg [15:0]   x,
    output reg [15:0]   y
);

parameter syncPulse_h= 128;
parameter backPorch_h= 88;
parameter activeVideo_h= 800;
parameter frontPorch_h= 40;
parameter syncPulse_v= 4;
parameter backPorch_v = 23;
parameter activeVideo_v = 600;
parameter frontPorch_v = 1;

localparam total_h = syncPulse_h + backPorch_h + activeVideo_h + frontPorch_h;
localparam total_v = syncPulse_v + backPorch_v + activeVideo_v + frontPorch_v;
localparam activeStart_h = syncPulse_h + backPorch_h;
localparam activeEnd_h = activeVideo_h + activeStart_h;
localparam activeStart_v = syncPulse_v + backPorch_v;
localparam activeEnd_v = activeVideo_v + activeStart_v;

wire video_vsync, video_valid_v;
wire video_hsync, video_valid_h;
reg [16:0] h_count;
reg [16:0] v_count;

always @ (posedge clk) begin
    if (rst) begin
        h_count <= 1'b1;
        v_count <= 1'b1;
    end else if (h_count == total_h) begin
        if (v_count == total_v) begin
            h_count <= 1'b1;
            v_count <= 1'b1;
        end else begin
            h_count <= 1'b1;
            v_count <= v_count + 1'b1;
        end
    end else begin
        h_count <= h_count + 1'b1;
    end
end

assign video_hsync = (h_count>=syncPulse_h) && (h_count < total_h);
assign video_valid_h = (h_count >= activeStart_h) && (h_count < activeEnd_h)
        && video_valid_v_o;
assign pre_video_valid_h_o = (h_count >= activeStart_h - 4)
        && (h_count < activeEnd_h - 4) && video_valid_v_o;
assign valid_frame = (h_count == total_h) && (v_count == total_v);

always @ (posedge clk) begin
    if(rst) begin
        video_vsync_o <= 1'b0;
        video_valid_v_o <= 1'b0; end
    else if(h_count == total_h) begin
        if(v_count == total_v)
            video_vsync_o <= 1'b0;
        else begin
            if(v_count == syncPulse_v) begin
                video_vsync_o <= 1'b1;
            end else if(v_count == activeStart_v) begin
                video_valid_v_o <= 1'b1;
            end else if(v_count == activeEnd_v) begin
                video_valid_v_o <= 1'b0;
            end
        end
    end
end

/* sync the video format to clk */
always @(posedge clk) begin
    if(rst) begin
        video_hsync_o <= 1'b0;
        video_valid_h_o <= 1'b0;
        video_hsync_o_2 <= 1'b0;
        video_valid_h_o_2 <= 1'b0;
    end else begin
        video_hsync_o <= video_hsync;
        video_valid_h_o <= video_valid_h;
        video_hsync_o_2 <= video_hsync_o;
        video_valid_h_o_2 <= video_valid_h_o;
    end    
end

/* Get XY Cordinates of screen */
always @(posedge clk)begin
    if(h_count >= activeStart_h && h_count <= activeEnd_h)begin
        x <= h_count - activeStart_h; //x + 1;
    end else begin
        x <= 0;
    end

    if(v_count >= activeStart_v && v_count <= activeEnd_v)begin
        y <= v_count - activeStart_v;
    end else begin
        y <= 0;
    end
end

endmodule
