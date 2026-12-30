// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module cpu_pic_lab(
 input wire clk,bus_reset,system_reset,input wire [7:0] irq,
 input wire valid,output wire ready,input wire write,address,inta,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,rsp_inta,
 input wire inta_end,output wire interrupt_request,
 output wire [7:0] irr,isr,imr,output wire initialized,output wire [1:0] ack_phase,
 output wire [31:0] operations,acknowledges
);
 palim_pic8259 pic(.*);
endmodule
