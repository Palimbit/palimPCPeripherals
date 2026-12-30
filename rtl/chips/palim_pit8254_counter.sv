// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// One counter of the Intel 8254, written from the 8254 data sheet (231164-005,
// September 1993); page numbers are the printed ones. It is not the 8253
// counter (palim_pit_channel) and shares no logic with it.
//
// `tick` is one CLK pulse of the data sheet (a rising and then a falling edge,
// p.10) as a one-clock enable of the service clock `clk`. GATE is sampled at
// the tick (p.17: sampled on the rising edge of CLK); a rising GATE edge seen
// on any service clock sets the trigger flip-flop, which the next tick samples
// and clears (p.17). Loads and decrements happen at the tick (p.17: on the
// falling edge of CLK). CPU accesses in the same service clock as a tick act
// after it: a count written then is loaded on the next tick.
module palim_pit8254_counter(
    input wire clk,reset,tick,gate,
    input wire control,          // control word for this counter, data[5:4]!=0
    input wire latch_count,      // counter latch command or read-back COUNT
    input wire latch_status,     // read-back STATUS
    input wire write_count,read_count,
    input wire [7:0] data,
    output wire [7:0] rdata,
    output reg out,
    output reg [15:0] ce,        // counting element, for observation only
    output wire [7:0] status,    // what a status latch would take now
    output wire bad_count        // this write completes an out-of-range count
);
    reg [5:0] ctrl;              // RW1 RW0 M2 M1 M0 BCD as last written (p.8, Figure 11)
    reg [15:0] cr;               // CRM:CRL (p.5)
    reg [15:0] ol;reg ol_valid;  // output latch, holding a latched count (p.5, p.8)
    reg [7:0] sl;reg sl_valid;   // latched status byte (p.8)
    reg write_msb,read_msb;      // byte pointers for LSB-then-MSB access
    reg null_count;              // p.9, Figure 12
    reg written;                 // a whole initial count has been written since the control word
    reg loaded;                  // CE holds a count loaded since the control word
    reg load_pending;            // load CR into CE on the next tick
    reg holding;                 // mode 0: first byte of two written, counting disabled (p.10)
    reg strobe_armed;            // modes 4 and 5: one strobe per load (p.15-16)
    reg odd;                     // mode 3: the count in use is odd (p.13)
    reg odd_extra;               // mode 3: odd count, high half, the extra CLK pulse at zero
    reg trigger,gate_q;          // trigger flip-flop and the previous GATE level (p.17)

    wire [1:0] rw=ctrl[5:4];
    wire bcd=ctrl[0];
    // M2 is a don't care for modes 2 and 3 (p.6, Figure 7): 110 is mode 2, 111 mode 3.
    wire [2:0] mode=ctrl[2] ? {1'b0,ctrl[2:1]}:ctrl[3:1];
    assign status={out,null_count,ctrl};

    // Count value after this write, if it completes the count. CRM and CRL
    // are cleared by the control word, so a one-byte format leaves the other
    // byte zero (p.5).
    wire complete=write_count && (rw!=2'd3 || write_msb);
    wire [15:0] incoming=rw==2'd1 ? {cr[15:8],data}:{data,cr[7:0]};
    wire invalid_bcd=bcd && (incoming[3:0]>4'd9 || incoming[7:4]>4'd9 || incoming[11:8]>4'd9 || incoming[15:12]>4'd9);
    // Figure 22 (p.17): minimum count 2 in modes 2 and 3; p.12: a count of 1 is illegal in mode 2.
    assign bad_count=complete && (invalid_bcd || ((mode==3'd2 || mode==3'd3) && incoming==16'd1));

    // Reads: a latched status first, then the latched count, else the CE (p.9).
    wire [15:0] source=ol_valid ? ol:ce;
    wire high=rw==2'd2 || (rw==2'd3 && read_msb);
    assign rdata=sl_valid ? sl : high ? source[15:8]:source[7:0];

    // Binary or BCD down count by one or two. 0 is the largest count: it
    // wraps to FFFFh or 9999 (p.17).
    function automatic [15:0] down(input [15:0] v,input decimal,input two);
        reg [15:0] q;reg borrow;reg [4:0] d0;
        begin
            if(!decimal)down=v-(two ? 16'd2:16'd1);
            else begin
                d0={1'b0,v[3:0]}-(two ? 5'd2:5'd1);borrow=d0[4];
                q[3:0]=borrow ? d0[3:0]+4'd10:d0[3:0];
                for(integer n=1;n<4;n=n+1)begin
                    q[n*4 +:4]=borrow ? (v[n*4 +:4]==4'd0 ? 4'd9:v[n*4 +:4]-4'd1):v[n*4 +:4];
                    borrow=borrow && v[n*4 +:4]==4'd0;
                end
                down=q;
            end
        end
    endfunction
    wire [15:0] next1=down(ce,bcd,1'b0);
    wire [15:0] next2=down(ce,bcd,1'b1);
    // Mode 3 loads an odd count minus one, an even count as it is (p.13).
    // Clearing bit 0 does both, in binary and in BCD.
    wire [15:0] square={cr[15:1],1'b0};
    wire trig_now=trigger || (gate && !gate_q);

    always @(posedge clk)begin
        if(reset)begin
            // The data sheet leaves the state after power-up undefined (p.5).
            // Reset gives mode 0, LSB then MSB, binary, OUT low, no count.
            ctrl<=6'b110000;cr<=0;ol<=0;ol_valid<=0;sl<=0;sl_valid<=0;write_msb<=0;read_msb<=0;
            null_count<=1;written<=0;loaded<=0;load_pending<=0;holding<=0;strobe_armed<=0;
            odd<=0;odd_extra<=0;trigger<=0;gate_q<=0;ce<=0;out<=0;
        end else begin
            gate_q<=gate;
            if(tick)trigger<=0;
            else if(gate && !gate_q)trigger<=1;
            if(tick)begin
                case(mode)
                3'd0:begin
                    if(load_pending)begin ce<=cr;load_pending<=0;null_count<=0;loaded<=1;end
                    else if(loaded && !holding && gate)begin
                        ce<=next1;if(next1==0)out<=1;
                    end
                end
                3'd1:begin
                    if(trig_now && written)begin ce<=cr;null_count<=0;loaded<=1;out<=0;end
                    else if(loaded)begin ce<=next1;if(next1==0)out<=1;end
                end
                3'd2:begin
                    if(load_pending || (trig_now && written))begin
                        ce<=cr;load_pending<=0;null_count<=0;loaded<=1;out<=1;
                    end else if(loaded && gate)begin
                        if(ce==16'd1)begin ce<=cr;null_count<=0;out<=1;end
                        else begin ce<=next1;if(next1==16'd1)out<=0;end
                    end
                end
                3'd3:begin
                    if(load_pending || (trig_now && written))begin
                        ce<=square;odd<=cr[0];odd_extra<=0;load_pending<=0;null_count<=0;loaded<=1;out<=1;
                    end else if(loaded && gate)begin
                        if(odd_extra)begin
                            ce<=square;odd<=cr[0];odd_extra<=0;null_count<=0;out<=0;
                        end else if(ce==16'd2)begin
                            if(odd && out)begin ce<=0;odd_extra<=1;end
                            else begin ce<=square;odd<=cr[0];null_count<=0;out<=!out;end
                        end else ce<=next2;
                    end
                end
                3'd4:begin
                    if(!out)out<=1;
                    if(load_pending)begin ce<=cr;load_pending<=0;null_count<=0;loaded<=1;strobe_armed<=1;end
                    else if(loaded && gate)begin
                        ce<=next1;if(next1==0 && strobe_armed)begin out<=0;strobe_armed<=0;end
                    end
                end
                default:begin // mode 5
                    if(!out)out<=1;
                    if(trig_now && written)begin ce<=cr;null_count<=0;loaded<=1;strobe_armed<=1;end
                    else if(loaded)begin
                        ce<=next1;if(strobe_armed && next1==0)begin out<=0;strobe_armed<=0;end
                    end
                end
                endcase
            end
            // Modes 2 and 3: GATE low sets OUT high at once, no CLK pulse needed (p.10, p.12).
            if((mode==3'd2 || mode==3'd3) && !gate)out<=1;

            if(read_count)begin
                if(sl_valid)sl_valid<=0;
                else begin
                    if(rw==2'd3)read_msb<=!read_msb;
                    if(ol_valid && (rw!=2'd3 || read_msb))ol_valid<=0;
                end
            end
            // A second latch before the first is read is ignored (p.8, p.9).
            if(latch_count && !ol_valid)begin ol<=ce;ol_valid<=1;end
            if(latch_status && !sl_valid)begin sl<={out,null_count,ctrl};sl_valid<=1;end
            if(write_count)begin
                if(rw==2'd1)cr[7:0]<=data;
                else if(rw==2'd2)cr[15:8]<=data;
                else if(!write_msb)begin
                    cr[7:0]<=data;write_msb<=1;
                    // Mode 0: the first byte stops counting and sets OUT low at once (p.10).
                    if(mode==3'd0)begin holding<=1;load_pending<=0;out<=0;end
                end else begin cr[15:8]<=data;write_msb<=0;end
                if(complete)begin
                    null_count<=1;written<=1;
                    case(mode)
                    3'd0:begin load_pending<=1;holding<=0;out<=0;end
                    3'd4:load_pending<=1;
                    // While counting, a new count waits for the end of the
                    // period or half-cycle (p.10, p.12), also when it comes
                    // in the service clock of the first load.
                    3'd2,3'd3:if(!loaded && !(tick && load_pending))load_pending<=1;
                    default:;
                    endcase
                end
            end
            // A control word resets the counter's control logic and sets OUT
            // to its initial state at once (p.17); CRM and CRL are cleared (p.5).
            if(control)begin
                ctrl<=data[5:0];cr<=0;ol_valid<=0;sl_valid<=0;write_msb<=0;read_msb<=0;
                null_count<=1;written<=0;loaded<=0;load_pending<=0;holding<=0;strobe_armed<=0;
                odd_extra<=0;trigger<=0;out<=data[3:1]!=3'd0;
            end
        end
    end
endmodule
