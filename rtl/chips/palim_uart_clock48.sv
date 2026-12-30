// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// 1.8432 MHz UART clock enable from a 48 MHz clock: 24 pulses every 625
// clocks, with the wrap test done before the addition.
module palim_uart_clock48(input wire clk,reset,output wire tick1843);
 reg [9:0] phase;
 wire wrap=phase>=10'd601;
 wire [9:0] step=wrap ? 10'd423:10'd24;
 assign tick1843=!reset && wrap;
 always @(posedge clk)if(reset)phase<=0;else phase<=phase+step;
endmodule
