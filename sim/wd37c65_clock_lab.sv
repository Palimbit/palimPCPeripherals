// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_wd37c65 at a chosen CLOCK_HZ, with that frequency on an output so the
// timing test can compute the data sheet times in clocks.
module wd37c65_clock_lab #(parameter integer CLOCK_HZ=48_000_000)(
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
 output wire [1:0] motion_started,output wire [31:0] clock_hz
);
 assign clock_hz=CLOCK_HZ;
 palim_wd37c65 #(.CLOCK_HZ(CLOCK_HZ)) chip(.*);
endmodule
