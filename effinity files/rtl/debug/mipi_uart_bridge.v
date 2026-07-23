module mipi_uart_bridge #(
    parameter CLKS_PER_BIT = 54
) (
    input         clk,

 /* Signals used by the MIPI RX Interface Designer instance */

    input         my_mipi_rx_VALID,
    input [63:0]  my_mipi_rx_DATA,

    output        uart_tx_pin
);

reg fifo_re = 0;
reg [3:0] state = 0;
reg send_uart = 0;
reg [7:0] out_data = 0;
reg [3:0] nibble_data = 0;
reg interval = 0;

reg [7:0] interval_tx_data = 0;
reg [3:0] cnt = 0;

wire [47:0] fifo_out_data;
wire fifo_empty;
wire uart_tx_done;
wire [7:0] uart_tx_data;

wire [47:0] rx_data_reverse;

assign rx_data_reverse = {
    my_mipi_rx_DATA[7:0],
    my_mipi_rx_DATA[15:8],
    my_mipi_rx_DATA[23:16],
    my_mipi_rx_DATA[31:24],
    my_mipi_rx_DATA[39:32],
    my_mipi_rx_DATA[47:40]
};

async_fifo uart_fifo (
    .a_rst_i(1'b0),
    .wr_clk_i(clk),
    .wr_en_i(my_mipi_rx_VALID),
    .wdata(rx_data_reverse),

    .rd_clk_i(clk),
    .rd_en_i(fifo_re),
    .rdata(fifo_out_data),
    .empty_o(fifo_empty)
);

always @(posedge clk) begin
    case(state)
        0: begin
            cnt <= 0;
            interval <= 0;
            if (~fifo_empty) begin
                fifo_re <= 1;
                state <= 1;
            end
        end

        1: begin
            fifo_re <= 0;
            state <= 2;
        end

        2: begin
            out_data <= fifo_out_data[47 - (cnt * 8) -: 8];
            cnt <= cnt + 1;
            interval <= 0;
            state <= 3;
        end

        3: begin
            nibble_data <= out_data[7:4];
            send_uart <= 1;
            state <= 4;
        end

        4: begin
            if (uart_tx_done) begin
                nibble_data <= out_data[3:0];
                send_uart <= 1;
                state <= 5;
            end else begin
                send_uart <= 0;
            end
        end

        5: begin
            if (uart_tx_done) begin
                interval <= 1;
                send_uart <= 1;
                interval_tx_data <= 8'h20;
                state <= 6;
            end else begin
                send_uart <= 0;
            end
        end

        6: begin
            send_uart <= 0;
            if (uart_tx_done) begin
                if (cnt == 6) begin
                    state <= 7;
                end else begin
                    state <= 2;
                end
            end
        end

        7: begin
            interval <= 1;
            send_uart <= 1;
            interval_tx_data <= 8'h0d;
            state <= 8;
        end

        8: begin
            if (uart_tx_done) begin
                state <= 9;
                interval_tx_data <= 8'h0a;
                send_uart <= 1;
                state <= 9;
            end else begin
                send_uart <= 0;
            end
        end

        9: begin
            send_uart <= 0;
            if (uart_tx_done) begin
                state <= 0;
            end
        end
    endcase
end

uart_tx #(
    .CLKS_PER_BIT(CLKS_PER_BIT)
) transmitter (
    .i_Rst_L(1'b1),
    .i_Clock(clk),
    .i_TX_DV(send_uart),
    .i_TX_Byte(interval ? interval_tx_data : uart_tx_data),
    .o_TX_Serial(uart_tx_pin),
    .o_TX_Done(uart_tx_done)
);

bin2ascii b2a (
    .binary(nibble_data),
    .ASCII_HEX(uart_tx_data)
);

endmodule

module bin2ascii(
    input wire [3:0] binary,
    output reg [7:0] ASCII_HEX
);
always@(binary)begin
    case(binary)
        4'h0 : ASCII_HEX = 8'h30;
        4'h1 : ASCII_HEX = 8'h31;
        4'h2 : ASCII_HEX = 8'h32;
        4'h3 : ASCII_HEX = 8'h33;
        4'h4 : ASCII_HEX = 8'h34;
        4'h5 : ASCII_HEX = 8'h35;
        4'h6 : ASCII_HEX = 8'h36;
        4'h7 : ASCII_HEX = 8'h37;
        4'h8 : ASCII_HEX = 8'h38;
        4'h9 : ASCII_HEX = 8'h39;
        4'hA : ASCII_HEX = 8'h41;
        4'hB : ASCII_HEX = 8'h42;
        4'hC : ASCII_HEX = 8'h43;
        4'hD : ASCII_HEX = 8'h44;
        4'hE : ASCII_HEX = 8'h45;
        4'hF : ASCII_HEX = 8'h46;
        default : ASCII_HEX = binary;
    endcase
end

endmodule
