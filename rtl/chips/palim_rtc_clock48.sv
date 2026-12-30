// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// 32.768 kHz clock enable from a 48 MHz clock, exact on average (256/375000).
// Independent of the CPU, reset and READY.
module palim_rtc_clock48(input wire clk,output wire tick32768);
 reg [18:0] phase;
 initial phase=0;
 wire [19:0] sum={1'b0,phase}+20'd256;
 assign tick32768=sum>=20'd375000;
 always @(posedge clk)phase<=19'(tick32768 ? sum-20'd375000:sum);
endmodule
