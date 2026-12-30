// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Test wrapper: every port of the floppy controller at the top.
module fdc_lab #(parameter ENABLE_B=0,parameter integer A_CYLINDERS=40)(
 output wire [7:0] a_cylinders,output wire [1:0] fitted_units,
 input wire clk,cold_reset,system_reset,
 input wire io_valid,output wire io_ready,input wire io_write,input wire [2:0] io_address,input wire [7:0] io_wdata,
 output wire io_rsp_valid,input wire io_rsp_ready,output wire [7:0] io_rdata,output wire io_error,
 input wire drive_ready,media_present,write_protected,drive_b_ready,media_b_present,write_b_protected,a_8spt,a_10spt,a_single_sided,
 output wire irq6,drq2,dma_active,input wire tc,dma_complete,
 input wire dma_valid,output wire dma_ready,input wire dma_write,input wire [7:0] dma_wdata,
 output wire dma_rsp_valid,input wire dma_rsp_ready,output wire [7:0] dma_rdata,output wire dma_error,
 output wire media_valid,input wire media_ready,output wire media_write,
 output wire [1:0] media_unit,output wire [10:0] media_lba,output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready,input wire [7:0] media_rdata,input wire [2:0] media_error,input wire media_deleted,
 output wire [5:0] dor,output wire [7:0] msr,output wire [31:0] io_operations,dma_bytes,media_operations,
 output wire [3:0] state_probe,
 output wire motion_us_tick,output wire [1:0] motion_active,output wire [3:0] motion_srt,output wire [1:0] motion_started,
 input wire fast,input wire [1:0] no_drive,input wire b_40_cylinders
);
 assign a_cylinders=8'(A_CYLINDERS);assign fitted_units=ENABLE_B!=0 ? 2'd2:2'd1;
 palim_fdc765 #(.ENABLE_B(ENABLE_B),.A_CYLINDERS(A_CYLINDERS)) fdc(.*);
endmodule
