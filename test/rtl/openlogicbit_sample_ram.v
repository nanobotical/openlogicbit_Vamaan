//-----------------------------------------------------------------
// OpenLogicBit dual-bank sample memory
//-----------------------------------------------------------------
// One-cycle registered write staging:
//   cycle N:   write_req_i/page_i/offset_i/sample_i are captured
//   cycle N+1: staged controls write sample_mem0/1
//
// Two-stage registered read staging:
//   cycle N:   read_req_i/page_i/offset_i are captured
//   cycle N+1: staged controls read both RAM banks into bank-local data regs
//   cycle N+2: staged page select chooses the registered bank output
//
// This keeps RAM WE/RE/address/data and post-RAM data muxes on short
// registered paths.
//-----------------------------------------------------------------
module openlogicbit_sample_ram
#(
    parameter NUM_CHANNELS = 8,
    parameter PAGE_DEPTH   = 131072,
    parameter PAGE_DEPTH_W = 17
)
(
    input                           clk,
    input                           rst,

    input                           write_req_i,
    input                           write_page_i,
    input      [PAGE_DEPTH_W-1:0]   write_offset_i,
    input      [NUM_CHANNELS-1:0]   write_sample_i,

    input                           read_req_i,
    input                           read_page_i,
    input      [PAGE_DEPTH_W-1:0]   read_offset_i,
    output reg [NUM_CHANNELS-1:0]   read_sample_o
);

(* syn_ramstyle = "block_ram" *) reg [NUM_CHANNELS-1:0] sample_mem0 [0:PAGE_DEPTH-1];
(* syn_ramstyle = "block_ram" *) reg [NUM_CHANNELS-1:0] sample_mem1 [0:PAGE_DEPTH-1];

reg                         write_en_q;
reg                         write_page_q;
reg [PAGE_DEPTH_W-1:0]      write_offset_q;
reg [NUM_CHANNELS-1:0]      write_sample_q;
reg                         read_en_q;
reg                         read_page_q;
reg [PAGE_DEPTH_W-1:0]      read_offset_q;
reg                         read_result_valid_q;
reg                         read_result_page_q;
reg [NUM_CHANNELS-1:0]      read_sample0_q;
reg [NUM_CHANNELS-1:0]      read_sample1_q;

always @(posedge clk)
begin
    if (rst)
    begin
        read_sample_o  <= {NUM_CHANNELS{1'b0}};
        write_en_q     <= 1'b0;
        write_page_q   <= 1'b0;
        write_offset_q <= {PAGE_DEPTH_W{1'b0}};
        write_sample_q <= {NUM_CHANNELS{1'b0}};
        read_en_q      <= 1'b0;
        read_page_q    <= 1'b0;
        read_offset_q  <= {PAGE_DEPTH_W{1'b0}};
        read_result_valid_q <= 1'b0;
        read_result_page_q  <= 1'b0;
        read_sample0_q <= {NUM_CHANNELS{1'b0}};
        read_sample1_q <= {NUM_CHANNELS{1'b0}};
    end
    else
    begin
        if (write_en_q)
        begin
            if (write_page_q)
                sample_mem1[write_offset_q] <= write_sample_q;
            else
                sample_mem0[write_offset_q] <= write_sample_q;
        end

        write_en_q     <= write_req_i;
        write_page_q   <= write_page_i;
        write_offset_q <= write_offset_i;
        write_sample_q <= write_sample_i;

        read_en_q     <= read_req_i;
        read_page_q   <= read_page_i;
        read_offset_q <= read_offset_i;

        read_result_valid_q <= read_en_q;
        if (read_en_q)
        begin
            read_result_page_q <= read_page_q;
            read_sample0_q     <= sample_mem0[read_offset_q];
            read_sample1_q     <= sample_mem1[read_offset_q];
        end

        if (read_result_valid_q)
            read_sample_o <= read_result_page_q ? read_sample1_q : read_sample0_q;
    end
end

endmodule
