// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The clock chip, its battery file and the disk port, as a core joins them.
module battery_file_lab #(parameter bit [2:0] PLACE=2,parameter bit [63:0] STAMP=64'h00000000_000ffc00,parameter bit BOARD_TIME=0,CENTURY=0)(
 input wire clk,reset,system_reset,tick32768,load,present,output wire busy,
 input wire seed_valid,output wire seed_ready,input wire [5:0] seed_address,input wire [7:0] seed_data,output wire [7:0] image_data,
 input wire valid,output wire ready,input wire write,address,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,
 output wire irq,uip,output wire [14:0] phase,output wire [5:0] index,
 input wire disk_valid,output wire disk_ready,input wire disk_write,input wire [1:0] disk_unit,input wire [31:0] disk_lba,
 input wire [8:0] disk_offset,input wire [7:0] disk_wdata,input wire disk_mark_deleted,output wire disk_rsp_valid,input wire disk_rsp_ready,
 output wire media_valid,input wire media_ready,output wire media_write,output wire [1:0] media_unit,output wire [31:0] media_lba,
 output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready,input wire [7:0] media_rdata,input wire media_error,
 // Time of the board: bytes from the test, or from the RTC of a MiSTer.
 input wire mister,input wire [64:0] mister_rtc,
 input wire packet_valid,output wire packet_ready,input wire [2:0] packet_index,input wire [7:0] packet_data,output wire time_done,century
);
 wire cv,cr,cw,ca,crv,crr;wire [7:0] cd;
 wire fv,fr,fw,frv;wire [8:0] fo;wire [7:0] fd;
 palim_rtc146818 rtc(.clk(clk),.bus_reset(reset),.system_reset(system_reset),.tick32768(tick32768),.power_good(1'b1),
  .seed_preserve_calendar(1'b0),.drive_config(),.config_checksum(),
  .seed_valid(seed_valid),.seed_ready(seed_ready),.seed_address(seed_address),.seed_data(seed_data),.image_data(image_data),
  .valid(cv),.ready(cr),.write(cw),.address(ca),.wdata(cd),.rsp_valid(crv),.rsp_ready(crr),.rdata(rdata),.error(),
  .nv_config_pair(),.irq(irq),.uip(uip),.sqw(),.operations(),.updates(),.index_probe(index),.phase_probe(phase));
 assign century=CENTURY;
 wire mv,time_ready;wire [2:0] mi;wire [7:0] md;
 assign packet_ready=time_ready && !mister;
 palim_time_packet mister_time(.clk(clk),.rtc(mister_rtc),.done(time_done),.ready(time_ready && mister),.valid(mv),.index(mi),.data(md));
 palim_battery_rtc #(.PLACE(PLACE),.STAMP(STAMP),.BOARD_TIME(BOARD_TIME),.CENTURY(CENTURY)) battery(.clk(clk),.reset(reset),.load(load),.present(present),.update(uip),.busy(busy),
  .guest_valid(valid),.guest_ready(ready),.guest_write(write),.guest_address(address),.guest_wdata(wdata),
  .guest_rsp_valid(rsp_valid),.guest_rsp_ready(rsp_ready),
  .rtc_valid(cv),.rtc_ready(cr),.rtc_write(cw),.rtc_address(ca),.rtc_wdata(cd),.rtc_rsp_valid(crv),.rtc_rsp_ready(crr),.rtc_rdata(rdata),
  .file_valid(fv),.file_ready(fr),.file_write(fw),.file_offset(fo),.file_wdata(fd),.file_rsp_valid(frv),.file_rdata(media_rdata),.file_error(media_error),
  .time_valid(mister ? mv:packet_valid),.time_ready(time_ready),.time_index(mister ? mi:packet_index),.time_data(mister ? md:packet_data),.time_done(time_done));
 palim_battery_media media(.*,.file_valid(fv),.file_ready(fr),.file_write(fw),.file_offset(fo),.file_wdata(fd),.file_rsp_valid(frv));
endmodule
