// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Gives the time that a MiSTer sends to its cores (RTC of hps_io) to
// palim_battery_rtc, one byte at a time and again from the first one until it
// is done. MiSTer sends it only once, when it loads the core, and the core may
// still be in its power on reset then: there is no reset here.
module palim_time_packet(
 input wire clk,
 input wire [64:0] rtc, // bit 64 changes with each time received
 input wire done,ready,output wire valid,output reg [2:0] index,output wire [7:0] data
);
 reg received,old;
 initial begin received=0;old=0;index=0;end
 assign valid=received && !done;
 assign data=rtc[{1'b0,index,3'b0}+:8];
 always @(posedge clk)begin
  old<=rtc[64];
  if(rtc[64]!=old)received<=1;
  if(valid && ready)index<=index+1'b1;
 end
endmodule
