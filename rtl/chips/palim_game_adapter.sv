// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// PC game control adapter at port 201h: one palim_ne558 quad timer for the
// four resistive inputs and four switch inputs, as on the IBM Game Control
// Adapter (6361493; IBM 5150 Technical Reference 6025005, p.2-117 to 2-121).
// Written from those documents; see docs/game_adapter.md.
//
// The board decodes the port and presents each accepted access here. A write
// (OUT 201h) is the FIRE pulse: it drives the four TRIGGER inputs of the 558
// low for one service clock, starting the four one-shots. A read (IN 201h)
// returns D7-D4 = the switch inputs (1 open, 0 pressed) and D3-D0 = the four
// one-shot outputs (1 while timing). Nothing else on the card has state.
//
// On the adapter each TIMING pin is charged through the potentiometer and a
// 2.2 kohm resistor (RP2) and timed by 0.01 uF (C11-C14); the adapter
// documents the time as 24.2 us + 0.011 us per ohm, which is 1.1 x RC.
// SERIES_OHMS, CAP_PF and TIME_CONSTANT_PERMILLE keep those values by default.
module palim_game_adapter #(
 // Frequency of the tick enable, in hertz.
 parameter integer TICK_HZ=1_000_000,
 // RP2: the resistor between each potentiometer and its TIMING pin.
 parameter integer SERIES_OHMS=2_200,
 // C11-C14: the timing capacitors, in picofarads.
 parameter integer CAP_PF=10_000,
 // 1000 x the factor between R x C and the time: 1100 is the adapter's
 // formula, 1000 the 558 data sheet's t = RC.
 parameter integer TIME_CONSTANT_PERMILLE=1100)(
 input wire clk,reset,
 input wire valid,output wire ready,input wire write,input wire [7:0] wdata,
 output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,
 input wire tick,                // one service clock wide, TICK_HZ times a second
 input wire [67:0] axis_ohms,    // potentiometer of input n (0 A-X, 1 A-Y, 2 B-X, 3 B-Y), ohms, bits 17n+16..17n
 input wire [3:0] axis_open,     // nothing connected to input n
 input wire [3:0] button,        // switch n pressed (0 A#1, 1 A#2, 2 B#1, 3 B#2)
 output wire [3:0] oneshot,      // the four one-shot outputs, D3-D0 of a read
 output reg [31:0] operations    // accepted accesses
);
 wire accept=valid && ready;
 assign ready=!rsp_valid;
 // FIRE: CS and IOW through the 74LS32 to the four TRIGGER pins.
 wire fire=accept && write;
 wire [71:0] timing_ohms;
 genvar n;
 generate for(n=0;n<4;n=n+1)begin:axis
  assign timing_ohms[18*n +:18]=18'(axis_ohms[17*n +:17])+18'(SERIES_OHMS);
 end endgenerate
 palim_ne558 #(.TICK_HZ(TICK_HZ),.CAP_PF(CAP_PF),.TIME_CONSTANT_PERMILLE(TIME_CONSTANT_PERMILLE)) timer(
  .clk(clk),.reset(reset),.tick(tick),
  .reset_pin(1'b1),              // RESET (pin 13) tied to +5 V
  .trigger({4{!fire}}),.timing_ohms(timing_ohms),.timing_open(axis_open),.out(oneshot));
 // The 1 kohm pull-ups of RP1 read 1 for an open switch; a pressed switch pulls to ground.
 wire [7:0] port={~button,oneshot};
 always @(posedge clk)begin
  if(reset)begin rsp_valid<=0;rdata<=0;error<=0;operations<=0;end
  else begin
   if(rsp_valid && rsp_ready)rsp_valid<=0;
   if(accept)begin
    rsp_valid<=1;operations<=operations+1'b1;
    // The 74LS244 drives the bus only for a read; a write is answered with
    // the port as it was before the fire pulse.
    rdata<=port;error<=1'b0;
   end
  end
 end
 wire unused=&{1'b0,wdata};
endmodule
