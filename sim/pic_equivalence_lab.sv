// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_pic8259 against its frozen copy at 8152bfa, same inputs, every output
// compared. MODE 0 is palim_pic8259 itself (palim_pic8259_core with CASCADE=0);
// MODE 1 is palim_pic8259_core with CASCADE=1, sp and cas_in free, for traffic
// that never programs SNGL=0 (the test keeps ICW1 bit 1 set in that mode).
module pic_equivalence_lab #(parameter integer MODE=0)(
 input wire clk,bus_reset,system_reset,input wire [7:0] irq,
 input wire valid,output wire ready,input wire write,address,inta,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,rsp_inta,
 input wire inta_end,output wire interrupt_request,
 output wire [7:0] irr,isr,imr,output wire initialized,output wire [1:0] ack_phase,
 output wire [31:0] operations,acknowledges,
 input wire sp,input wire [2:0] cas_in,output wire cas_drive,output wire rsp_drive,
 output wire cascade_single,output wire equivalent
);
 assign cascade_single=MODE!=0;
 wire p_ready,p_rsp_valid,p_error,p_rsp_inta,p_interrupt_request,p_initialized;
 wire [7:0] p_rdata,p_irr,p_isr,p_imr;wire [1:0] p_ack_phase;wire [31:0] p_operations,p_acknowledges;
 /* verilator lint_off UNUSEDSIGNAL */
 wire [2:0] cas_out;
 /* verilator lint_on UNUSEDSIGNAL */
 generate if(MODE==0)begin:shared
  palim_pic8259 chip(.clk(clk),.bus_reset(bus_reset),.system_reset(system_reset),.irq(irq),
   .valid(valid),.ready(ready),.write(write),.address(address),.inta(inta),.wdata(wdata),
   .rsp_valid(rsp_valid),.rsp_ready(rsp_ready),.rdata(rdata),.error(error),.rsp_inta(rsp_inta),
   .inta_end(inta_end),.interrupt_request(interrupt_request),.irr(irr),.isr(isr),.imr(imr),
   .initialized(initialized),.ack_phase(ack_phase),.operations(operations),.acknowledges(acknowledges));
  assign cas_out=0;assign cas_drive=0;assign rsp_drive=0;
 end else begin:cascade_one
  palim_pic8259_core #(.CASCADE(1)) chip(.*);
 end endgenerate
 palim_pic8259_previous previous(.clk(clk),.bus_reset(bus_reset),.system_reset(system_reset),.irq(irq),
  .valid(valid),.ready(p_ready),.write(write),.address(address),.inta(inta),.wdata(wdata),
  .rsp_valid(p_rsp_valid),.rsp_ready(rsp_ready),.rdata(p_rdata),.error(p_error),.rsp_inta(p_rsp_inta),
  .inta_end(inta_end),.interrupt_request(p_interrupt_request),.irr(p_irr),.isr(p_isr),.imr(p_imr),
  .initialized(p_initialized),.ack_phase(p_ack_phase),.operations(p_operations),.acknowledges(p_acknowledges));
 assign equivalent={ready,rsp_valid,rdata,error,rsp_inta,interrupt_request,irr,isr,imr,initialized,
  ack_phase,operations,acknowledges}=={p_ready,p_rsp_valid,p_rdata,p_error,p_rsp_inta,
  p_interrupt_request,p_irr,p_isr,p_imr,p_initialized,p_ack_phase,p_operations,p_acknowledges};
endmodule
