// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// One counter of the OPTi F82C206 counter/timer subsystem (8254 compatible).
// Written from the OPTi 82C206 data sheet 912-3000-026 rev 0.1 ("206 p.",
// printed pages 33-38) and, where it defers to the 8254, the Intel 8254 data
// sheet 231164-005 ("8254 p."). docs/f82c206.md lists every reading.
//
// tick is one clk-wide pulse per TMRCLK pulse (the falling edge, where the
// counting element is loaded or decremented, 206 p.34). gate is the GATE
// level; its rising edge sets a trigger flip-flop that the next tick samples
// and clears (206 p.38, 8254 p.17). The control word, latch and data strobes
// are one clk wide and come from the subsystem decoder; data_rd marks the end
// of a read of this counter, rdata is the byte that read returns.
module palim_f82c206_counter(
    input wire clk,reset,tick,gate,
    input wire cw_wr,input wire [5:0] cw,   // RW1 RW0 M2 M1 M0 BCD
    input wire latch_count,latch_status,
    input wire data_wr,input wire [7:0] wdata,
    input wire data_rd,
    output wire [7:0] rdata,
    output reg out
);
    reg [1:0] rw;
    reg [2:0] mode_bits;          // M2-M0 exactly as written (status byte)
    reg bcd;
    reg [15:0] cr,ce,ol;
    reg [7:0] status;
    reg ol_latched,status_latched;
    reg wr_msb,rd_msb;            // byte pointers for RW = 11
    reg null_count;
    reg load_pending;             // CR to CE on the next tick
    reg loaded;                   // CE holds a count since the control word
    reg hold;                     // mode 0: first byte of two written
    reg armed;                    // modes 1, 4, 5: one OUT pulse is due
    reg trig,gate_q;
    reg m3_extra;                 // mode 3, odd count: extra high tick
    reg have_cr;                  // a count was written since the control word
    // Modes X10 and X11 are modes 2 and 3 (206 p.35).
    wire [2:0] mode=mode_bits[1] ? {1'b0,mode_bits[1:0]}:mode_bits;

    function [15:0] dec1(input [15:0] v,input b);
        reg [3:0] d0,d1,d2,d3;
        begin
            if(!b)dec1=v-16'd1;
            else begin
                d0=v[3:0];d1=v[7:4];d2=v[11:8];d3=v[15:12];
                if(d0!=0)d0=d0-4'd1;
                else begin
                    d0=4'd9;
                    if(d1!=0)d1=d1-4'd1;
                    else begin
                        d1=4'd9;
                        if(d2!=0)d2=d2-4'd1;
                        else begin d2=4'd9;d3=(d3!=0) ? d3-4'd1:4'd9; end
                    end
                end
                dec1={d3,d2,d1,d0};
            end
        end
    endfunction
    // A rising edge in the clk of the tick counts as a trigger for that tick.
    wire trig_now=trig || (gate && !gate_q);
    wire [15:0] ce_m1=dec1(ce,bcd);
    wire [15:0] ce_m2=dec1(ce_m1,bcd);
    wire [15:0] cr_even={cr[15:1],1'b0};
    wire [15:0] src=ol_latched ? ol:ce;
    assign rdata=status_latched ? status:
                 rw==2'b10 ? src[15:8]:
                 rw==2'b11 && rd_msb ? src[15:8]:src[7:0];

    // After a reset the state of the counter is undefined (206 p.34). The
    // model starts in mode 0 with no count, OUT low.
    initial begin
        rw=2'b01;mode_bits=3'd0;bcd=0;cr=0;ce=0;ol=0;status=0;ol_latched=0;status_latched=0;
        wr_msb=0;rd_msb=0;null_count=0;load_pending=0;loaded=0;hold=0;armed=0;trig=0;gate_q=0;
        m3_extra=0;out=0;
    end

    always @(posedge clk) begin
        gate_q<=gate;
        if(gate && !gate_q)trig<=1'b1;
        // Modes 2 and 3: GATE low forces OUT high at once (206 p.38).
        if((mode==3'd2 || mode==3'd3) && !gate)out<=1'b1;
        if(reset) begin
            rw<=2'b01;mode_bits<=3'd0;bcd<=0;ol_latched<=0;status_latched<=0;wr_msb<=0;rd_msb<=0;
            null_count<=0;load_pending<=0;loaded<=0;hold<=0;armed<=0;trig<=0;m3_extra<=0;out<=0;
        end else if(cw_wr) begin
            // A control word resets the counter logic and sets OUT to its
            // initial level: low in mode 0, high in the others (206 p.37).
            rw<=cw[5:4];mode_bits<=cw[3:1];bcd<=cw[0];
            null_count<=1;load_pending<=0;loaded<=0;hold<=0;armed<=0;m3_extra<=0;
            wr_msb<=0;rd_msb<=0;ol_latched<=0;status_latched<=0;
            out<=cw[3:1]!=3'd0;
        end else begin
            if(latch_count && !ol_latched) begin ol<=ce;ol_latched<=1; end
            if(latch_status && !status_latched) begin
                status<={out,null_count,rw,mode_bits,bcd};status_latched<=1;
            end
            if(data_rd) begin
                if(status_latched)status_latched<=0;
                else if(rw==2'b11) begin
                    rd_msb<=!rd_msb;
                    if(rd_msb)ol_latched<=0;
                end else ol_latched<=0;
            end
            if(data_wr) begin : count_write
                reg complete;
                complete=1'b1;
                case(rw)
                    2'b01:cr<={8'h00,wdata};
                    2'b10:cr<={wdata,8'h00};
                    default: begin
                        if(!wr_msb) begin cr[7:0]<=wdata;complete=1'b0; end
                        else cr[15:8]<=wdata;
                        wr_msb<=!wr_msb;
                    end
                endcase
                // Mode 0: writing a count sets OUT low at once and the first
                // of two bytes stops the count (8254 p.10).
                if(mode==3'd0) begin
                    out<=1'b0;
                    hold<=!complete;
                end
                if(complete) begin
                    null_count<=1;
                    // Modes 0 and 4 load on the next tick; modes 2 and 3 load
                    // the first count on the next tick and later counts at the
                    // end of the current cycle; modes 1 and 5 on a trigger.
                    if(mode==3'd0 || mode==3'd4 || ((mode==3'd2 || mode==3'd3) && !loaded))
                        load_pending<=1;
                end
            end
            if(tick) begin
                trig<=1'b0;
                case(mode)
                    3'd0: if(load_pending) begin
                        ce<=cr;load_pending<=0;loaded<=1;null_count<=0;
                    end else if(loaded && gate && !hold) begin
                        ce<=ce_m1;
                        if(ce_m1==16'd0)out<=1'b1;
                    end
                    3'd1: if(trig_now && have_cr) begin
                        ce<=cr;null_count<=0;loaded<=1;out<=1'b0;armed<=1;
                    end else if(loaded) begin
                        ce<=ce_m1;
                        if(ce_m1==16'd0 && armed) begin out<=1'b1;armed<=0; end
                    end
                    3'd2: if(load_pending || (trig_now && loaded)) begin
                        ce<=cr;load_pending<=0;loaded<=1;null_count<=0;out<=1'b1;
                    end else if(loaded && gate) begin
                        if(!out) begin ce<=cr;null_count<=0;out<=1'b1; end
                        else begin
                            ce<=ce_m1;
                            if(ce_m1==16'd1)out<=1'b0;
                        end
                    end
                    3'd3: if(load_pending || (trig_now && loaded)) begin
                        ce<=cr_even;load_pending<=0;loaded<=1;null_count<=0;out<=1'b1;m3_extra<=0;
                    end else if(loaded && gate) begin
                        if(m3_extra) begin
                            m3_extra<=0;out<=1'b0;ce<=cr_even;null_count<=0;
                        end else if(ce==16'd2) begin
                            if(out && cr[0]) begin ce<=16'd0;m3_extra<=1; end
                            else begin out<=!out;ce<=cr_even;null_count<=0; end
                        end else ce<=ce_m2;
                    end
                    3'd4: begin
                        if(!out)out<=1'b1;
                        if(load_pending) begin
                            ce<=cr;load_pending<=0;loaded<=1;null_count<=0;armed<=1;
                        end else if(loaded && gate) begin
                            ce<=ce_m1;
                            if(ce_m1==16'd0 && armed) begin out<=1'b0;armed<=0; end
                        end
                    end
                    default: begin // mode 5
                        if(!out)out<=1'b1;
                        if(trig_now && have_cr) begin
                            ce<=cr;null_count<=0;loaded<=1;armed<=1;
                        end else if(loaded) begin
                            ce<=ce_m1;
                            if(ce_m1==16'd0 && armed) begin out<=1'b0;armed<=0; end
                        end
                    end
                endcase
            end
        end
    end

    // Modes 1 and 5 need a count written since the control word before a
    // trigger can load it.
    always @(posedge clk)
        if(reset || cw_wr)have_cr<=0;
        else if(data_wr && (rw!=2'b11 || wr_msb))have_cr<=1;
    initial have_cr=0;
endmodule
