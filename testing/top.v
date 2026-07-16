{\rtf1\ansi\ansicpg1252\cocoartf2869
\cocoatextscaling0\cocoaplatform0{\fonttbl\f0\fswiss\fcharset0 Helvetica;}
{\colortbl;\red255\green255\blue255;}
{\*\expandedcolortbl;;}
\margl1440\margr1440\vieww11520\viewh8400\viewkind0
\pard\tx566\tx1133\tx1700\tx2267\tx2834\tx3401\tx3968\tx4535\tx5102\tx5669\tx6236\tx6803\pardirnatural\partightenfactor0

\f0\fs24 \cf0 cat > top.v <<'EOF'\
`timescale 1ns / 1ps\
\
(* top *)\
module top (\
    (* iopad_external_pin, clkbuf_inhibit *)\
    input wire i_clk,\
\
    (* iopad_external_pin *)\
    output wire o_j017,\
\
    (* iopad_external_pin *)\
    output wire o_j017_oe,\
\
    (* iopad_external_pin *)\
    output wire o_clk_en\
);\
\
    // 50 MHz clock:\
    // 50 MHz / (2 * 250) = 100 kHz\
    localparam integer HALF_PERIOD_CYCLES = 250;\
\
    reg [7:0] counter = 8'd0;\
    reg       signal  = 1'b0;\
\
    always @(posedge i_clk) begin\
        if (counter == HALF_PERIOD_CYCLES - 1) begin\
            counter <= 8'd0;\
            signal  <= ~signal;\
        end else begin\
            counter <= counter + 1'b1;\
        end\
    end\
\
    assign o_j017    = signal;\
    assign o_j017_oe = 1'b1;\
    assign o_clk_en  = 1'b1;\
\
endmodule\
EOF}