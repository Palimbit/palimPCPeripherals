// SPDX-License-Identifier: GPL-3.0-or-later
// Nominal PC1512 1.8432MHz oscillator represented as a service-clock enable.
module uart_clock_area_previous(input wire clk,reset,output wire tick1843);
 reg [9:0] phase;
 wire [10:0] sum={1'b0,phase}+11'd24;
 assign tick1843=!reset && sum>=11'd625;
 always @(posedge clk)if(reset)phase<=0;else phase<=10'(tick1843 ? sum-11'd625:sum);
endmodule
