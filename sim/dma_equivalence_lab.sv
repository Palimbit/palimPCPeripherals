// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_dma8237 against its frozen copy at 81199de, same inputs, every output
// compared. MODE 0 is palim_dma8237 itself (palim_dma8237_core with PLAIN=0);
// MODE 1 is palim_dma8237_core with PLAIN=1, for traffic that stays inside what
// a plain chip shares with the old one (the test constrains it in that mode).
module dma_equivalence_lab #(parameter integer MODE=0)(
 /* verilator lint_off SYMRSVDWORD */
 input wire clk,reset,abort,tick4,
 /* verilator lint_on SYMRSVDWORD */
 input wire io_valid,output wire io_ready,input wire io_write,
 input wire [9:0] io_address,input wire [7:0] io_wdata,
 output wire io_rsp_valid,input wire io_rsp_ready,output wire [7:0] io_rdata,output wire io_error,
 input wire [3:0] dreq,input wire eop_n,
 output wire hrq,input wire grant,
 output wire transfer_valid,input wire transfer_ready,
 output wire [19:0] transfer_address,output wire [1:0] transfer_channel,transfer_type,
 input wire transfer_rsp_valid,output wire transfer_rsp_ready,input wire transfer_error,
 output wire busy,output wire [3:0] dack_n,output wire tc_pulse,
 output wire fault,output wire [31:0] transfers,io_operations,
 output wire [63:0] address_probe,count_probe,output wire [3:0] mask_probe,
 output wire [7:0] command_probe,
 output wire plain,output wire equivalent
);
 assign plain=MODE!=0;
 wire p_io_ready,p_io_rsp_valid,p_io_error,p_hrq,p_transfer_valid,p_transfer_rsp_ready,p_busy,p_tc_pulse,p_fault;
 wire [7:0] p_io_rdata,p_command_probe;wire [19:0] p_transfer_address;wire [1:0] p_transfer_channel,p_transfer_type;
 wire [3:0] p_dack_n,p_mask_probe;wire [31:0] p_transfers,p_io_operations;wire [63:0] p_address_probe,p_count_probe;
 generate if(MODE==0)begin:shared
  palim_dma8237 chip(.*);
 end else begin:plain_chip
  palim_dma8237_core #(.PLAIN(1)) chip(.*);
 end endgenerate
 palim_dma8237_previous previous(.clk(clk),.reset(reset),.abort(abort),.tick4(tick4),
  .io_valid(io_valid),.io_ready(p_io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(io_wdata),
  .io_rsp_valid(p_io_rsp_valid),.io_rsp_ready(io_rsp_ready),.io_rdata(p_io_rdata),.io_error(p_io_error),
  .dreq(dreq),.eop_n(eop_n),.hrq(p_hrq),.grant(grant),
  .transfer_valid(p_transfer_valid),.transfer_ready(transfer_ready),.transfer_address(p_transfer_address),
  .transfer_channel(p_transfer_channel),.transfer_type(p_transfer_type),
  .transfer_rsp_valid(transfer_rsp_valid),.transfer_rsp_ready(p_transfer_rsp_ready),.transfer_error(transfer_error),
  .busy(p_busy),.dack_n(p_dack_n),.tc_pulse(p_tc_pulse),.fault(p_fault),.transfers(p_transfers),
  .io_operations(p_io_operations),.address_probe(p_address_probe),.count_probe(p_count_probe),
  .mask_probe(p_mask_probe),.command_probe(p_command_probe));
 assign equivalent={io_ready,io_rsp_valid,io_rdata,io_error,hrq,transfer_valid,transfer_address,transfer_channel,
  transfer_type,transfer_rsp_ready,busy,dack_n,tc_pulse,fault,transfers,io_operations,address_probe,count_probe,
  mask_probe,command_probe}=={p_io_ready,p_io_rsp_valid,p_io_rdata,p_io_error,p_hrq,p_transfer_valid,
  p_transfer_address,p_transfer_channel,p_transfer_type,p_transfer_rsp_ready,p_busy,p_dack_n,p_tc_pulse,p_fault,
  p_transfers,p_io_operations,p_address_probe,p_count_probe,p_mask_probe,p_command_probe};
endmodule
