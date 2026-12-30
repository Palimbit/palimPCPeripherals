// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module cpu_pit_lab(
 input wire clk,reset,rise,fall,gate,control,write_count,read_count,input wire [7:0] data,
 output wire [7:0] rdata,output wire out,output wire [15:0] count,output wire bad_count,
 input wire valid,write,input wire [9:0] address,input wire [7:0] wdata,
 output wire ready,rsp_valid,input wire rsp_ready,output wire [7:0] io_rdata,output wire error,
 input wire system_reset,pit_out2,parity_error,io_check,ndp_irq,keyboard_valid,input wire [7:0] keyboard_data,
 output wire keyboard_ready,keyboard_clock,keyboard_ack,irq1,nmi,speaker,gate2,reset_request,
 output wire [7:0] port_b,output wire [31:0] operations,
 input wire p_valid,p_write,input wire [1:0] p_address,input wire [7:0] p_wdata,
 output wire p_ready,p_rsp_valid,input wire p_rsp_ready,output wire [7:0] p_rdata,output wire p_error,
 output wire [2:0] p_out,output wire p_tick,output wire [31:0] p_operations
);
 palim_pit_channel channel(.*);
 pc1512_system_control system_ports(.cold_reset(reset),.keyboard_reset(1'b0),.rdata(io_rdata),.*);
 palim_pit8253 chip(.clk(clk),.reset(reset),.valid(p_valid),.ready(p_ready),.write(p_write),.address(p_address),.wdata(p_wdata),
 .rsp_valid(p_rsp_valid),.rsp_ready(p_rsp_ready),.rdata(p_rdata),.error(p_error),.gate2(gate),.out(p_out),.tick(p_tick),.operations(p_operations));
endmodule
