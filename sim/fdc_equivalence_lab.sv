// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_fdc765 against a frozen previous version, same inputs, every output
// compared. Proves the extension inputs, tied off in palim_fdc765, change
// nothing for existing consumers. REFERENCE 0 is the file at 8d783d2, before
// palim_fdc765_core; 1 is the file at 757694d, before timer_tick. The drive
// busy bits of the main status register are left out: they now last until
// SENSE INTERRUPT STATUS (see fdc_datasheet_test.cpp). A SEEK or RECALIBRATE
// to a unit that is not fitted reaches both as one to drive A: the previous
// versions let it overwrite the status of drive A (see
// fdc_refused_seek_test.cpp). An EOT below R reaches both as R: the previous
// versions refused it (see fdc_eot_test.cpp).
module fdc_equivalence_lab #(parameter ENABLE_B=0,parameter integer A_CYLINDERS=40,parameter integer REFERENCE=0)(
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
 input wire fast,
 output wire equivalent
);
 // Both drives fitted and drive B of 80 cylinders, as the previous versions assume.
 wire [1:0] no_drive=2'b0;wire b_40_cylinders=1'b0;
 wire unfitted=io_address==5 && fdc.fdc.state==4'd1 && fdc.fdc.arg_count==0 && (fdc.fdc.command[4:0]==7 || fdc.fdc.command[4:0]==15) &&
   (io_wdata[1:0]>1 || (ENABLE_B==0 && io_wdata[0]));
 wire early_eot=io_address==5 && fdc.fdc.state==4'd1 && fdc.fdc.arg_count==5 && fdc.fdc.arg_need==8 && io_wdata<fdc.fdc.args[3];
 wire [7:0] given=unfitted ? {io_wdata[7:2],2'b0}:early_eot ? fdc.fdc.args[3]:io_wdata;
 palim_fdc765 #(.ENABLE_B(ENABLE_B),.A_CYLINDERS(A_CYLINDERS)) fdc(.io_wdata(given),.*);
 wire p_io_ready,p_io_rsp_valid,p_io_error,p_irq6,p_drq2,p_dma_active,p_dma_ready,p_dma_rsp_valid,p_dma_error;
 wire [7:0] p_io_rdata,p_dma_rdata,p_media_wdata,p_msr;
 wire p_media_valid,p_media_write,p_media_mark_deleted,p_media_rsp_ready,p_motion_us_tick;
 wire [1:0] p_media_unit,p_motion_active,p_motion_started;wire [10:0] p_media_lba;wire [8:0] p_media_offset;
 wire [5:0] p_dor;wire [31:0] p_io_operations,p_dma_bytes,p_media_operations;wire [3:0] p_state_probe,p_motion_srt;
 generate if(REFERENCE==0)begin:before_core
  palim_fdc765_previous #(.ENABLE_B(ENABLE_B),.A_CYLINDERS(A_CYLINDERS)) previous(
   .clk(clk),.cold_reset(cold_reset),.system_reset(system_reset),
   .io_valid(io_valid),.io_ready(p_io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(given),
   .io_rsp_valid(p_io_rsp_valid),.io_rsp_ready(io_rsp_ready),.io_rdata(p_io_rdata),.io_error(p_io_error),
   .drive_ready(drive_ready),.media_present(media_present),.write_protected(write_protected),
   .drive_b_ready(drive_b_ready),.media_b_present(media_b_present),.write_b_protected(write_b_protected),
   .a_8spt(a_8spt),.a_10spt(a_10spt),.a_single_sided(a_single_sided),
   .irq6(p_irq6),.drq2(p_drq2),.dma_active(p_dma_active),.tc(tc),.dma_complete(dma_complete),
   .dma_valid(dma_valid),.dma_ready(p_dma_ready),.dma_write(dma_write),.dma_wdata(dma_wdata),
   .dma_rsp_valid(p_dma_rsp_valid),.dma_rsp_ready(dma_rsp_ready),.dma_rdata(p_dma_rdata),.dma_error(p_dma_error),
   .media_valid(p_media_valid),.media_ready(media_ready),.media_write(p_media_write),
   .media_unit(p_media_unit),.media_lba(p_media_lba),.media_offset(p_media_offset),.media_wdata(p_media_wdata),.media_mark_deleted(p_media_mark_deleted),
   .media_rsp_valid(media_rsp_valid),.media_rsp_ready(p_media_rsp_ready),.media_rdata(media_rdata),.media_error(media_error),.media_deleted(media_deleted),
   .dor(p_dor),.msr(p_msr),.io_operations(p_io_operations),.dma_bytes(p_dma_bytes),.media_operations(p_media_operations),.state_probe(p_state_probe),
   .motion_us_tick(p_motion_us_tick),.motion_active(p_motion_active),.motion_srt(p_motion_srt),.motion_started(p_motion_started));
 end else begin:before_timer_tick
  palim_fdc765_split_previous #(.ENABLE_B(ENABLE_B),.A_CYLINDERS(A_CYLINDERS)) previous(
   .clk(clk),.cold_reset(cold_reset),.system_reset(system_reset),
   .io_valid(io_valid),.io_ready(p_io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(given),
   .io_rsp_valid(p_io_rsp_valid),.io_rsp_ready(io_rsp_ready),.io_rdata(p_io_rdata),.io_error(p_io_error),
   .drive_ready(drive_ready),.media_present(media_present),.write_protected(write_protected),
   .drive_b_ready(drive_b_ready),.media_b_present(media_b_present),.write_b_protected(write_b_protected),
   .a_8spt(a_8spt),.a_10spt(a_10spt),.a_single_sided(a_single_sided),
   .irq6(p_irq6),.drq2(p_drq2),.dma_active(p_dma_active),.tc(tc),.dma_complete(dma_complete),
   .dma_valid(dma_valid),.dma_ready(p_dma_ready),.dma_write(dma_write),.dma_wdata(dma_wdata),
   .dma_rsp_valid(p_dma_rsp_valid),.dma_rsp_ready(dma_rsp_ready),.dma_rdata(p_dma_rdata),.dma_error(p_dma_error),
   .media_valid(p_media_valid),.media_ready(media_ready),.media_write(p_media_write),
   .media_unit(p_media_unit),.media_lba(p_media_lba),.media_offset(p_media_offset),.media_wdata(p_media_wdata),.media_mark_deleted(p_media_mark_deleted),
   .media_rsp_valid(media_rsp_valid),.media_rsp_ready(p_media_rsp_ready),.media_rdata(media_rdata),.media_error(media_error),.media_deleted(media_deleted),
   .dor(p_dor),.msr(p_msr),.io_operations(p_io_operations),.dma_bytes(p_dma_bytes),.media_operations(p_media_operations),.state_probe(p_state_probe),
   .motion_us_tick(p_motion_us_tick),.motion_active(p_motion_active),.motion_srt(p_motion_srt),.motion_started(p_motion_started));
 end endgenerate
 reg msr_read;always @(posedge clk)if(io_valid && io_ready)msr_read<=!io_write && io_address==4;
 wire [7:0] shown=msr_read ? 8'hf0:8'hff;
 assign equivalent={io_ready,io_rsp_valid,io_rdata & shown,io_error,irq6,drq2,dma_active,dma_ready,dma_rsp_valid,dma_rdata,dma_error,
   media_valid,media_write,media_unit,media_lba,media_offset,media_wdata,media_mark_deleted,media_rsp_ready,
   dor,msr[7:4],io_operations,dma_bytes,media_operations,state_probe,motion_us_tick,motion_active,motion_srt,motion_started}==
  {p_io_ready,p_io_rsp_valid,p_io_rdata & shown,p_io_error,p_irq6,p_drq2,p_dma_active,p_dma_ready,p_dma_rsp_valid,p_dma_rdata,p_dma_error,
   p_media_valid,p_media_write,p_media_unit,p_media_lba,p_media_offset,p_media_wdata,p_media_mark_deleted,p_media_rsp_ready,
   p_dor,p_msr[7:4],p_io_operations,p_dma_bytes,p_media_operations,p_state_probe,p_motion_us_tick,p_motion_active,p_motion_srt,p_motion_started};
endmodule
