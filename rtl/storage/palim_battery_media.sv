// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Adds the file of palim_battery_rtc to the byte port of the disk images, as
// sector 0 of unit 3. The disks go first. The port takes one request at a time
// and holds ready low until its response has been taken; the read data and the
// error of a response go to both sides.
module palim_battery_media(
 input wire clk,reset,
 input wire disk_valid,output wire disk_ready,input wire disk_write,input wire [1:0] disk_unit,input wire [31:0] disk_lba,
 input wire [8:0] disk_offset,input wire [7:0] disk_wdata,input wire disk_mark_deleted,
 output wire disk_rsp_valid,input wire disk_rsp_ready,
 input wire file_valid,output wire file_ready,input wire file_write,input wire [8:0] file_offset,input wire [7:0] file_wdata,
 output wire file_rsp_valid,
 output wire media_valid,input wire media_ready,output wire media_write,output wire [1:0] media_unit,output wire [31:0] media_lba,
 output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready
);
 reg mine;
 assign media_valid=disk_valid || file_valid;
 assign media_write=disk_valid ? disk_write:file_write;
 assign media_unit=disk_valid ? disk_unit:2'd3;
 assign media_lba=disk_valid ? disk_lba:32'd0;
 assign media_offset=disk_valid ? disk_offset:file_offset;
 assign media_wdata=disk_valid ? disk_wdata:file_wdata;
 assign media_mark_deleted=disk_valid && disk_mark_deleted;
 assign disk_ready=media_ready;
 assign file_ready=media_ready && !disk_valid;
 assign disk_rsp_valid=media_rsp_valid && !mine;
 assign file_rsp_valid=media_rsp_valid && mine;
 assign media_rsp_ready=mine || disk_rsp_ready;
 always @(posedge clk)if(reset)mine<=0;else if(media_valid && media_ready)mine<=!disk_valid;
endmodule
