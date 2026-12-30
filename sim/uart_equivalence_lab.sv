// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module uart_equivalence_lab(
 input wire clk,bus_reset,system_reset,tick1843,
 input wire valid,output wire ready,input wire write,input wire [2:0] address,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,
 input wire sin,cts_n,dsr_n,ri_n,dcd_n,
 output wire sout,dtr_n,rts_n,out1_n,out2_n,irq,irq4,
 output wire [31:0] operations,transmitted,received,
 output wire baud_tick,output wire [7:0] lsr_probe,msr_probe,output wire clock_tick,output wire equivalent
);
 pc1512_uart8250 uart(.*);
 pc1512_uart_clock oscillator(.clk(clk),.reset(bus_reset),.tick1843(clock_tick));
 wire previous_ready;
 wire previous_rsp_valid;
 wire [7:0] previous_rdata;
 wire previous_error;
 wire previous_sout;
 wire previous_dtr_n;
 wire previous_rts_n;
 wire previous_out1_n;
 wire previous_out2_n;
 wire previous_irq;
 wire previous_irq4;
 wire [31:0] previous_operations;
 wire [31:0] previous_transmitted;
 wire [31:0] previous_received;
 wire previous_baud_tick;
 wire [7:0] previous_lsr_probe;
 wire [7:0] previous_msr_probe;
 uart_area_previous previous(.ready(previous_ready),.rsp_valid(previous_rsp_valid),.rdata(previous_rdata),.error(previous_error),.sout(previous_sout),.dtr_n(previous_dtr_n),.rts_n(previous_rts_n),.out1_n(previous_out1_n),.out2_n(previous_out2_n),.irq(previous_irq),.irq4(previous_irq4),.operations(previous_operations),.transmitted(previous_transmitted),.received(previous_received),.baud_tick(previous_baud_tick),.lsr_probe(previous_lsr_probe),.msr_probe(previous_msr_probe),.*);
 wire previous_clock_tick;uart_clock_area_previous reference_clock(.clk(clk),.reset(bus_reset),.tick1843(previous_clock_tick));
 assign equivalent={ready,rsp_valid,rdata,error,sout,dtr_n,rts_n,out1_n,out2_n,irq,irq4,operations,transmitted,received,baud_tick,lsr_probe,msr_probe,clock_tick}=={previous_ready,previous_rsp_valid,previous_rdata,previous_error,previous_sout,previous_dtr_n,previous_rts_n,previous_out1_n,previous_out2_n,previous_irq,previous_irq4,previous_operations,previous_transmitted,previous_received,previous_baud_tick,previous_lsr_probe,previous_msr_probe,previous_clock_tick};
endmodule
