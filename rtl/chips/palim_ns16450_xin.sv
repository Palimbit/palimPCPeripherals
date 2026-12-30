// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// XIN enable for palim_ns16450: one clk-wide pulse per cycle of a 1.8432 MHz
// clock, the crystal frequency of the divisor table of the NS16450 data sheet
// (Table III, p.4-30). The service clock CLOCK_HZ is not a multiple of
// 1.8432 MHz in general: a phase accumulator adds XIN_HZ/g modulo CLOCK_HZ/g
// (g their greatest common divisor) per clock, so the average rate is exact and
// each period is the floor or the ceiling of CLOCK_HZ/XIN_HZ clocks. At 80 MHz
// that is 72 pulses every 3125 clocks, periods of 43 or 44 clocks. CLOCK_HZ
// must be at least twice XIN_HZ.
module palim_ns16450_xin #(parameter int CLOCK_HZ=80_000_000,parameter int XIN_HZ=1_843_200)(
    input wire clk,reset,output reg xin_tick
);
    function automatic int gcd(input int a,input int b);
        int x,y,t;
        x=a;y=b;
        // Euclid needs fewer than 48 steps for 32-bit operands; a fixed bound
        // keeps the loop constant for synthesis.
        for(int i=0;i<48;i++)if(y!=0)begin t=x%y;x=y;y=t;end
        return x;
    endfunction
    localparam int G=gcd(CLOCK_HZ,XIN_HZ);
    localparam int STEP=XIN_HZ/G,MODULUS=CLOCK_HZ/G;
    localparam int W=$clog2(MODULUS+STEP)+1;
    reg [W-1:0] phase;
    wire [W-1:0] next=phase+W'(STEP);
    always @(posedge clk)begin
        if(reset)begin phase<=0;xin_tick<=0;end
        else if(next>=W'(MODULUS))begin phase<=next-W'(MODULUS);xin_tick<=1;end
        else begin phase<=next;xin_tick<=0;end
    end
endmodule
