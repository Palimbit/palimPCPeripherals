// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The two coordinate registers of the Amstrad PC1512 mouse port (Technical
// Reference Manual, section 1.16). Motion events are synchronous
// to clk: one asserted step per edge is one 1/8 mm increment, positive=right/up.
// Raw XA/XB/YA/YB decoding and M1/M2 keyboard transport belong to adapters.
module palim_amstrad_xt_mouse(
 input wire clk,bus_reset,system_reset,
 input wire x_step,x_positive,y_step,y_positive,
 input wire valid,output wire ready,input wire write,input wire [1:0] address,
 output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,
 output reg [7:0] x_count,y_count,output reg [31:0] operations
);
 assign ready=!rsp_valid && !bus_reset && !system_reset;
 wire accept=valid && ready;
 // Explicit model policies pending hardware measurement: reset clears both;
 // a clear wins over a coincident step on that axis. Read snapshots pre-edge.
 always @(posedge clk)begin
  if(bus_reset || system_reset)begin x_count<=0;y_count<=0;end
  else begin
   if(x_step)x_count<=x_positive ? x_count+8'd1:x_count-8'd1;
   if(y_step)y_count<=y_positive ? y_count+8'd1:y_count-8'd1;
   if(accept && write && address==0)x_count<=0;
   if(accept && write && address==2)y_count<=0;
  end
  if(bus_reset)begin rsp_valid<=0;rdata<=0;error<=0;operations<=0;end
  else begin
   // Warm reset clears motion but drains the already accepted snapshot.
   if(rsp_valid && rsp_ready)rsp_valid<=0;
   if(accept)begin
    rsp_valid<=1;operations<=operations+1'b1;rdata<=0;error<=0;
    if(address[0])begin rdata<=8'hff;error<=1;end
    else if(!write)rdata<=address[1] ? y_count:x_count;
   end
  end
 end
endmodule
