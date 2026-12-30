// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// NE558 quad timer: four edge-triggered monostable timers, each timed by one
// external resistor and one capacitor (t = RC), with a common RESET pin and
// open-collector outputs. Written from the NE558 product specification
// (Philips Semiconductors, 31 August 1994, printed pages 378-381).
//
// Each timer is a flip-flop set by a falling trigger edge and cleared when its
// capacitor, charged through the timing resistor, reaches the threshold
// (0.63 VCC, p.379). Here the capacitor charge is the time elapsed since the
// trigger, counted in ticks of a clock enable of TICK_HZ and expressed in
// equivalent ohms: every tick adds 1/(TICK_HZ x C x K) ohms, and the timer
// ends at the first tick that brings the sum to the timing resistance R, that
// is after K x R x C (rounded up to a whole tick). K = 1 is the data sheet's
// "Time period equals RC" (p.378); TIME_CONSTANT_PERMILLE = 1000 x K lets a
// board use its own calibration. See docs/game_adapter.md.
module palim_ne558 #(
 // Frequency of the tick enable, in hertz.
 parameter integer TICK_HZ=1_000_000,
 // Timing capacitor of each timer, in picofarads.
 parameter integer CAP_PF=10_000,
 // 1000 x the factor between R x C and the period (1000: t = RC, p.378).
 parameter integer TIME_CONSTANT_PERMILLE=1000)(
 input wire clk,reset,          // service clock; reset: power-on of the model, all timers idle
 input wire tick,               // one service clock wide, TICK_HZ times a second
 input wire reset_pin,          // RESET pin (13): 0 below 0.8 V, outputs low and triggers inhibited (p.379 note 2)
 input wire [3:0] trigger,      // TRIGGER pins A-D (3, 6, 11, 14), as logic levels
 input wire [71:0] timing_ohms, // resistance from VCC to the TIMING pin of timer n, bits 18n+17..18n
 input wire [3:0] timing_open,  // no resistor on the TIMING pin of timer n: the capacitor does not charge
 output wire [3:0] out          // OUTPUT pins A-D (1, 7, 10, 16): 1 = output off (high through its pull-up), during timing
);
 // Fixed point: elapsed time in units of 2^-20 ohm. STEP = 2^20 x 10^15 /
 // (TICK_HZ x CAP_PF x TIME_CONSTANT_PERMILLE), rounded, in two 64-bit stages.
 localparam [63:0] DEN=64'(TICK_HZ)*64'(CAP_PF)*64'(TIME_CONSTANT_PERMILLE);
 localparam [63:0] NUM=64'd4_096_000_000_000_000_000;   // 2^12 x 10^15
 localparam [63:0] STEP64=((NUM/DEN)<<8)+((NUM%DEN<<8)+DEN/64'd2)/DEN;
 generate if(DEN>64'h007F_FFFF_FFFF_FFFF || NUM/DEN>=64'h4000_0000 || STEP64==64'd0 || STEP64>=64'h0000_0040_0000_0000)begin:bad_step
`ifdef ALTERA_RESERVED_QIS
  // Quartus 21.1 Lite rejects $error in a generate block (Error 10170):
  // instantiating a module that does not exist stops elaboration instead.
  palim_ne558_TICK_HZ_CAP_PF_out_of_range invalid_time_base();
`else
  $error("palim_ne558: TICK_HZ x CAP_PF x TIME_CONSTANT_PERMILLE out of range");
`endif
 end endgenerate
 localparam [39:0] STEP=STEP64[39:0];
 genvar n;
 generate for(n=0;n<4;n=n+1)begin:timer
  reg [39:0] elapsed;
  reg q;     // the timer flip-flop: 1 while timing
  assign out[n]=q;
  reg armed;  // trigger high on the previous clock (p.379 note 1)
  wire [39:0] sum=elapsed+STEP;
  wire running=q && tick && !timing_open[n];
  // The capacitor reaches the threshold: the flip-flop clears, the output
  // sinks again and the capacitor is discharged.
  wire ending=running && sum>={2'b00,timing_ohms[18*n +:18],20'd0};
  // "The trigger functions only on the falling edge of the trigger pulse only
  // after previously being high. After reset, the trigger must be brought high
  // and then low" (p.379 note 1). A falling edge while the timer runs finds
  // the flip-flop already set and changes nothing; one in the clock the timer
  // ends starts it again.
  wire fire=reset_pin && armed && !trigger[n] && (!q || ending);
  always @(posedge clk)begin
   if(reset)begin q<=1'b0;armed<=1'b0;elapsed<=40'd0;end
   else begin
    armed<=reset_pin && trigger[n];
    // RESET below 0.8 V: outputs low, triggers inhibited (p.379 note 2).
    if(!reset_pin)begin q<=1'b0;elapsed<=40'd0;end
    else if(fire)begin q<=1'b1;elapsed<=40'd0;end
    else if(ending)begin q<=1'b0;elapsed<=40'd0;end
    else if(running)elapsed<=sum;
   end
  end
 end endgenerate
endmodule
