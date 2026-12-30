// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Motherboard receiver of the Amstrad keyboard: eight falling clock edges,
// MSB first. No PS/2 framing. The ACK line belongs to the port A latch.
module palim_amstrad_xt_keyboard_rx(
 input wire clk,reset,enabled,clock_pin,data_pin,
 output reg valid,input wire ready,output reg [7:0] data,output reg [31:0] received
);
 reg [1:0] clock_sync,data_sync;reg previous_clock,armed;reg [1:0] enable_wait;reg [2:0] count;reg [6:0] shift;
 always @(posedge clk)begin
  clock_sync<={clock_sync[0],clock_pin};data_sync<={data_sync[0],data_pin};previous_clock<=clock_sync[1];
  if(reset)begin clock_sync<=3;data_sync<=3;previous_clock<=1;armed<=0;enable_wait<=3;count<=0;shift<=0;valid<=0;data<=0;received<=0;end
  else if(!enabled)begin count<=0;valid<=0;armed<=0;enable_wait<=3;end
  else begin
   if(valid && ready)valid<=0;
   if(enable_wait!=0)enable_wait<=enable_wait-1'b1;
   else if(!armed && clock_sync[1] && previous_clock)armed<=1;
   if(armed && previous_clock && !clock_sync[1] && !valid)begin
    shift<={shift[5:0],data_sync[1]};count<=count+1'b1;
    if(count==7)begin data<={shift[6:0],data_sync[1]};valid<=1;received<=received+1'b1;end
   end
  end
 end
endmodule
