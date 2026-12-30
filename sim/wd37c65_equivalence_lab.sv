// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The frozen palim_wd37c65_fdc765_previous (the module at e33dc89, reference
// of the differential test) against the frozen copy at 757694d, same inputs,
// every output compared. OVERRIDE 0 leaves every parameter at its default (CLOCK_HZ 48 MHz
// and the derived MEDIA_TIMEOUT_CLOCKS and MISSING_MARK_CLOCKS); 1 passes
// explicit short times to both, so the timeouts happen often.
module wd37c65_equivalence_lab #(parameter integer OVERRIDE=0)(
 input wire clk,input wire cold_reset,input wire reset,input wire io_valid,output wire io_ready,
 input wire io_write,input wire [2:0] io_address,input wire [7:0] io_wdata,output wire io_rsp_valid,
 input wire io_rsp_ready,output wire [7:0] io_rdata,output wire io_error,output wire [7:0] io_rdata_driven,
 input wire two_speed_spindle,input wire dchg_enable,input wire [1:0] drive_installed,
 input wire [3:0] drive_type,input wire [5:0] media_type,input wire [1:0] media_present,
 input wire [1:0] write_protected,input wire [1:0] disk_changed,output wire irq,output wire drq,
 output wire irq_enable,output wire drq_enable,input wire tc,input wire dma_complete,input wire dma_valid,
 output wire dma_ready,input wire dma_write,input wire [7:0] dma_wdata,output wire dma_rsp_valid,
 input wire dma_rsp_ready,output wire [7:0] dma_rdata,output wire dma_error,output wire media_valid,
 input wire media_ready,output wire media_write,output wire [1:0] media_unit,output wire [11:0] media_lba,
 output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready,input wire [7:0] media_rdata,
 input wire [2:0] media_error,input wire media_deleted,output wire [3:0] drive_select,
 output wire [1:0] motor_on,output wire rpm,output wire [1:0] step_pulse,output wire [1:0] mode,
 output wire [1:0] control,output wire [7:0] operations,output wire [7:0] msr,output wire [3:0] state_probe,
 output wire motion_us_tick,output wire [1:0] motion_active,output wire [3:0] motion_srt,
 output wire [1:0] motion_started,output wire equivalent
);
 wire p_io_ready;wire p_io_rsp_valid;wire [7:0] p_io_rdata;wire p_io_error;wire [7:0] p_io_rdata_driven;
 wire p_irq;wire p_drq;wire p_irq_enable;wire p_drq_enable;wire p_dma_ready;wire p_dma_rsp_valid;
 wire [7:0] p_dma_rdata;wire p_dma_error;wire p_media_valid;wire p_media_write;wire [1:0] p_media_unit;
 wire [11:0] p_media_lba;wire [8:0] p_media_offset;wire [7:0] p_media_wdata;wire p_media_mark_deleted;
 wire p_media_rsp_ready;wire [3:0] p_drive_select;wire [1:0] p_motor_on;wire p_rpm;wire [1:0] p_step_pulse;
 wire [1:0] p_mode;wire [1:0] p_control;wire [7:0] p_operations;wire [7:0] p_msr;wire [3:0] p_state_probe;
 wire p_motion_us_tick;wire [1:0] p_motion_active;wire [3:0] p_motion_srt;wire [1:0] p_motion_started;
 generate if(OVERRIDE==0)begin:defaults
  palim_wd37c65_fdc765_previous chip(.*);
  palim_wd37c65_previous previous(
   .clk(clk),.cold_reset(cold_reset),.reset(reset),.io_valid(io_valid),.io_ready(p_io_ready),.io_write(io_write),
   .io_address(io_address),.io_wdata(io_wdata),.io_rsp_valid(p_io_rsp_valid),.io_rsp_ready(io_rsp_ready),
   .io_rdata(p_io_rdata),.io_error(p_io_error),.io_rdata_driven(p_io_rdata_driven),
   .two_speed_spindle(two_speed_spindle),.dchg_enable(dchg_enable),.drive_installed(drive_installed),
   .drive_type(drive_type),.media_type(media_type),.media_present(media_present),
   .write_protected(write_protected),.disk_changed(disk_changed),.irq(p_irq),.drq(p_drq),
   .irq_enable(p_irq_enable),.drq_enable(p_drq_enable),.tc(tc),.dma_complete(dma_complete),.dma_valid(dma_valid),
   .dma_ready(p_dma_ready),.dma_write(dma_write),.dma_wdata(dma_wdata),.dma_rsp_valid(p_dma_rsp_valid),
   .dma_rsp_ready(dma_rsp_ready),.dma_rdata(p_dma_rdata),.dma_error(p_dma_error),.media_valid(p_media_valid),
   .media_ready(media_ready),.media_write(p_media_write),.media_unit(p_media_unit),.media_lba(p_media_lba),
   .media_offset(p_media_offset),.media_wdata(p_media_wdata),.media_mark_deleted(p_media_mark_deleted),
   .media_rsp_valid(media_rsp_valid),.media_rsp_ready(p_media_rsp_ready),.media_rdata(media_rdata),
   .media_error(media_error),.media_deleted(media_deleted),.drive_select(p_drive_select),.motor_on(p_motor_on),
   .rpm(p_rpm),.step_pulse(p_step_pulse),.mode(p_mode),.control(p_control),.operations(p_operations),.msr(p_msr),
   .state_probe(p_state_probe),.motion_us_tick(p_motion_us_tick),.motion_active(p_motion_active),
   .motion_srt(p_motion_srt),.motion_started(p_motion_started));
 end else begin:short_times
  palim_wd37c65_fdc765_previous #(.MEDIA_TIMEOUT_CLOCKS(40),.MISSING_MARK_CLOCKS(30000)) chip(.*);
  palim_wd37c65_previous #(.MEDIA_TIMEOUT_CLOCKS(40),.MISSING_MARK_CLOCKS(30000)) previous(
   .clk(clk),.cold_reset(cold_reset),.reset(reset),.io_valid(io_valid),.io_ready(p_io_ready),.io_write(io_write),
   .io_address(io_address),.io_wdata(io_wdata),.io_rsp_valid(p_io_rsp_valid),.io_rsp_ready(io_rsp_ready),
   .io_rdata(p_io_rdata),.io_error(p_io_error),.io_rdata_driven(p_io_rdata_driven),
   .two_speed_spindle(two_speed_spindle),.dchg_enable(dchg_enable),.drive_installed(drive_installed),
   .drive_type(drive_type),.media_type(media_type),.media_present(media_present),
   .write_protected(write_protected),.disk_changed(disk_changed),.irq(p_irq),.drq(p_drq),
   .irq_enable(p_irq_enable),.drq_enable(p_drq_enable),.tc(tc),.dma_complete(dma_complete),.dma_valid(dma_valid),
   .dma_ready(p_dma_ready),.dma_write(dma_write),.dma_wdata(dma_wdata),.dma_rsp_valid(p_dma_rsp_valid),
   .dma_rsp_ready(dma_rsp_ready),.dma_rdata(p_dma_rdata),.dma_error(p_dma_error),.media_valid(p_media_valid),
   .media_ready(media_ready),.media_write(p_media_write),.media_unit(p_media_unit),.media_lba(p_media_lba),
   .media_offset(p_media_offset),.media_wdata(p_media_wdata),.media_mark_deleted(p_media_mark_deleted),
   .media_rsp_valid(media_rsp_valid),.media_rsp_ready(p_media_rsp_ready),.media_rdata(media_rdata),
   .media_error(media_error),.media_deleted(media_deleted),.drive_select(p_drive_select),.motor_on(p_motor_on),
   .rpm(p_rpm),.step_pulse(p_step_pulse),.mode(p_mode),.control(p_control),.operations(p_operations),.msr(p_msr),
   .state_probe(p_state_probe),.motion_us_tick(p_motion_us_tick),.motion_active(p_motion_active),
   .motion_srt(p_motion_srt),.motion_started(p_motion_started));
 end endgenerate
 assign equivalent={io_ready,io_rsp_valid,io_rdata,io_error,io_rdata_driven,irq,drq,irq_enable,drq_enable,dma_ready,
  dma_rsp_valid,dma_rdata,dma_error,media_valid,media_write,media_unit,media_lba,media_offset,
  media_wdata,media_mark_deleted,media_rsp_ready,drive_select,motor_on,rpm,step_pulse,mode,control,
  operations,msr,state_probe,motion_us_tick,motion_active,motion_srt,motion_started}==
  {p_io_ready,p_io_rsp_valid,p_io_rdata,p_io_error,p_io_rdata_driven,p_irq,p_drq,p_irq_enable,
  p_drq_enable,p_dma_ready,p_dma_rsp_valid,p_dma_rdata,p_dma_error,p_media_valid,p_media_write,
  p_media_unit,p_media_lba,p_media_offset,p_media_wdata,p_media_mark_deleted,p_media_rsp_ready,
  p_drive_select,p_motor_on,p_rpm,p_step_pulse,p_mode,p_control,p_operations,p_msr,p_state_probe,
  p_motion_us_tick,p_motion_active,p_motion_srt,p_motion_started};
endmodule
