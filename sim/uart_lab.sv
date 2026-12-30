// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module cpu_uart_lab(
 input wire clk,bus_reset,system_reset,tick1843,
 input wire valid,output wire ready,input wire write,input wire [2:0] address,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,
 input wire sin,cts_n,dsr_n,ri_n,dcd_n,
 output wire sout,dtr_n,rts_n,out1_n,out2_n,irq,irq4,
 output wire [31:0] operations,transmitted,received,
 output wire baud_tick,output wire [7:0] lsr_probe,msr_probe,output wire clock_tick
);
 palim_uart8250 uart(.*);
 palim_uart_clock48 oscillator(.clk(clk),.reset(bus_reset),.tick1843(clock_tick));
endmodule
