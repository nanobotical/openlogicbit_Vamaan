create_clock -period 40.0000 tx_pixel_clk
create_clock -period 20.0000 tx_vga_clk
create_clock -period 40.0000 rx_pixel_clk
create_clock -period 10.0000 mipi_rx_cal_clk
create_clock -period 10.0000 system_clk
set_clock_groups -exclusive -group {rx_pixel_clk} -group {mipi_rx_cal_clk} -group {system_clk} -group {tx_pixel_clk tx_vga_clk}
