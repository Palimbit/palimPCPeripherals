// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The 8254 of palim_pit8254 with the registers of the three counters in block
// RAM and one 8-bit down counter that serves them in turn. The sources and the
// readings are those of palim_pit8254_counter (231164-005, page numbers below).
//
// A CLK pulse or an access takes a turn of five clocks a counter: the counters
// of a pulse finish 6, 11 and 16 clocks after it, an access 6 clocks (16 for a
// read-back command) after it is taken, and OUT changes there. An access under
// way when the pulse comes is finished first. GATE and the trigger are taken
// at the pulse. Two pulses of one counter must be 40 clocks or more apart.
// In the clock of a pulse a count or a control word is written after it, and a
// read or a latch takes the count before it, as in palim_pit8254.
// error does not report counts outside Figure 22 (p.17).
module palim_pit8254_compact(
    input wire clk,reset,input wire valid,output wire ready,input wire write,
    input wire [1:0] address,input wire [7:0] wdata,
    output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,
    input wire [2:0] clk_tick,input wire [2:0] gate,output reg [2:0] out
);
    // ---- Registers of the counters. bytes: CE, CR and OL, low byte first,
    // at {counter,0 CE / 1 CR / 2 OL,high}. state: the control word (p.8,
    // Figure 11), the latched status and the flags.
    (* ramstyle="M9K, no_rw_check" *) reg [7:0] bytes[0:31];
    (* ramstyle="M9K, no_rw_check" *) reg [3:0][8:0] state[0:3];
    integer i;
    initial begin for(i=0;i<32;i=i+1)bytes[i]=0;for(i=0;i<4;i=i+1)state[i]=0;end
    reg [7:0] q;reg [3:0][8:0] s;
    wire [5:0] ctrl=s[0][5:0];wire [7:0] status=s[1][7:0];
    // written: a whole count has been written since the control word; loaded:
    // CE holds a count since then; pending: load CR on the next pulse;
    // holding: mode 0, first byte of two written (p.10); armed: modes 4 and 5,
    // one strobe a load (p.15-16); odd, extra: mode 3, odd count in use and
    // its extra pulse at zero (p.13).
    wire null_count=s[2][0],written=s[2][1],loaded=s[2][2],pending=s[2][3],holding=s[2][4],armed=s[2][5];
    wire odd=s[3][0],extra=s[3][1],write_msb=s[3][2],read_msb=s[3][3],latched=s[3][4],status_latched=s[3][5];
    wire [1:0] rw=ctrl[5:4];wire bcd=ctrl[0];
    // M2 is a don't care for modes 2 and 3 (p.6, Figure 7).
    wire m23=ctrl[2],m3=ctrl[2] && ctrl[1],m0=ctrl[3:1]==3'd0,edged=!m23 && ctrl[1],m45=ctrl[3] && !m23;

    // ---- Turns.
    reg busy,access,starting;        // a round runs; of an access, not a pulse; the one after reset
    reg [1:0] c;reg [2:0] step;
    reg [2:0] pulse;                 // CLK pulse waiting for its turn
    reg [2:0] gate_q,edge_seen,level,trigger;
    reg serving;                     // this turn is a pulse of counter c
    reg waiting;                     // access taken, not begun
    reg [2:0] older;                 // the pulses that came before it and are still to be served
    reg [7:0] data;reg [1:0] a;reg writing;
    assign ready=!waiting && !(busy && access) && !rsp_valid && !reset;
    wire control=writing && a==2'd3;
    wire readback=control && (&data[7:6]);
    wire command=control && !readback && data[5:4]!=2'd0 || starting;
    wire mine=!readback || data[3'(c)+3'd1];
    wire latch_count=access && mine && control && !command && !(readback && data[5]);
    wire latch_status=access && mine && readback && !data[4];
    wire program_=access && command;
    wire put=access && writing && !control;
    wire get=access && !writing && a!=2'd3;
    wire tick=!access && serving;
    wire final_=step==3'd4;

    // ---- What the pulse does (Figures 15-20).
    wire g=level[c],t=trigger[c];
    wire load=tick && ((!edged && pending) || ((edged || m23) && t && written) || (m3 && extra && loaded && g));
    wire count=tick && !load && loaded && (edged || (g && !(m0 && holding)));
    reg borrow,zero,one,low_bit;     // of the count after this pulse
    wire reload=count && zero && m23 && !(m3 && odd && out[c]);
    wire move=load || reload;
    // 0 is the largest count: it wraps to FFFFh or 9999 (p.17).
    wire first=step==3'd1;
    wire [1:0] amount=!count || step[2] || (&step[1:0]) ? 2'd0:first ? {m3,!m3}:{1'b0,borrow};
    wire [8:0] less={1'b0,q}-{7'b0,amount};
    wire low_borrow=!q[3] && less[3];
    wire [7:0] down={less[7],less[6:5]&~{2{bcd && less[8]}},less[4:3],less[2:1]&~{2{bcd && low_borrow}},
        // Mode 3 loads an odd count minus one (p.13).
        less[0] && !(m3 && move && step==3'd3)};
    wire upper_zero=down[7:1]==0;

    // ---- CPU side of a counter.
    wire high=rw[1] && (!rw[0] || (writing ? write_msb:read_msb));
    wire complete=put && (rw!=2'd3 || write_msb);
    wire [4:0] read_address={c,get && step==3'd1 ? {latched,1'b0,high}:{1'b0,step[1:0]}};
    // Steps 1-2 write CE (or OL, to latch it), 3-4 CE from CR, or CR itself.
    wire [4:0] write_address={c,latch_count,put || (program_ && step[2:1]!=2'b00 && !(step==3'd2)),put ? high:!step[0]};
    wire we=busy && ((step==3'd1 || step==3'd2) ? count || (latch_count && !latched) || starting:
        (step==3'd3 || step==3'd4) && (move || program_ || (put && final_)));
    always @(posedge clk)begin
        if(we)bytes[write_address]<=access && (put || program_) ? data & {8{!program_}}:down;
        q<=bytes[read_address];
    end
    wire next_out=program_ ? data[3:1]!=3'd0:
        put && m0 ? 1'b0:
        !tick ? out[c]:
        m23 ? (load ? !(m3 && extra && !pending && !(t && written)):reload ? !out[c] || !m3:count && one && !m3 ? 1'b0:out[c]):
        m45 ? !(count && zero && armed):
        load && edged ? 1'b0:count && zero || out[c];
    always @(posedge clk)begin
        if(busy && final_ && (tick || (access && mine)))begin
            if(program_)state[c][0]<={3'b0,data[5:0]};
            // A second latch before the first is read is ignored (p.8, p.9).
            if(latch_status && !status_latched)state[c][1]<={1'b0,out[c],null_count,ctrl};
            state[c][2]<=program_ ? 9'b1:{3'b0,
                load || (armed && !(count && zero)),
                put && m0 ? !complete:holding,
                put ? (complete ? pending || m0 || (ctrl[3:1]==3'd4) || (m23 && !loaded):pending && !m0):pending && !load,
                loaded || load,
                written || complete,
                (null_count || complete) && !move};
            state[c][3]<=program_ ? 9'b0:{3'b0,
                (status_latched && !get) || latch_status,
                (latched && !(get && !status_latched && (rw!=2'd3 || read_msb))) || latch_count,
                read_msb ^ (get && !status_latched && rw==2'd3),
                put ? rw==2'd3 && !write_msb:write_msb,
                (extra || (count && zero && m3 && odd && out[c])) && !move,
                move ? low_bit:odd};
        end
        s<=state[c];
    end
    reg [2:0] square;                // counters in modes 2 and 3
    wire single=access && !readback && !starting;
    wire due=pulse[c] && (!waiting || older[c]);
    // A counter without a pulse gives its turn away.
    wire skip=step==3'd0 && !access && !due;
    wire round_end=(final_ || skip) && (single || c==2'd2);
    always @(posedge clk)begin
        gate_q<=gate;
        for(i=0;i<3;i=i+1)begin
            if(clk_tick[i])begin pulse[i]<=1;level[i]<=gate[i];trigger[i]<=edge_seen[i] || (gate[i] && !gate_q[i]);edge_seen[i]<=0;end
            else if(gate[i] && !gate_q[i])edge_seen[i]<=1;
        end
        // Modes 2 and 3: GATE low sets OUT high at once (p.10, p.12).
        for(i=0;i<3;i=i+1)if(square[i] && !gate[i])out[i]<=1;
        if(rsp_valid && rsp_ready)rsp_valid<=0;
        if(valid && ready)begin waiting<=1;older<=pulse | (clk_tick & {3{write && !(address==2'd3 && ((&wdata[7:6]) || wdata[5:4]==0))}});data<=wdata;a<=address;writing<=write;end
        if(!busy)begin
            step<=0;c<=0;
            if(waiting && older==0)begin
                busy<=1;access<=1;waiting<=0;
                if(!readback)c<=control ? data[7:6]:a;
            end else if(pulse!=0)begin busy<=1;access<=0;end
        end else begin
            if(step==3'd0)serving<=due;
            step<=final_ || skip ? 3'd0:step+3'd1;
            if(final_ || skip)c<=c+2'd1;
            if(step==3'd1 || step==3'd2)begin
                borrow<=less[8];
                zero<=upper_zero && !down[0] && (first || zero);
                one<=upper_zero && (first ? down[0]:!down[0] && one);
            end
            if(step==3'd3)low_bit<=q[0];
            if(get && step==3'd2)rdata<=status_latched ? status:q;
            if(final_)begin
                out[c]<=next_out || (tick && m23 && !gate[c]);
                if(program_)begin edge_seen[c]<=0;square[c]<=data[2];end
                if(tick)begin pulse[c]<=0;older[c]<=0;end
            end
            if(round_end)begin
                busy<=0;starting<=0;
                if(access && !starting)begin
                    rsp_valid<=1;error<=(!writing && a==2'd3) || (readback && data[0]);
                    // A1 A0 = 11 with RD is a no-operation, the bus floats (Figure 14, p.9).
                    if(writing || a==2'd3)rdata<=8'hff;
                end
            end
        end
        if(reset)begin
            // Reset gives every counter mode 0, LSB then MSB, binary, OUT low,
            // no count: a control word 30h for each.
            busy<=1;access<=1;starting<=1;c<=0;step<=0;waiting<=0;data<=8'h30;a<=2'd3;writing<=1;
            rsp_valid<=0;rdata<=0;error<=0;pulse<=0;edge_seen<=0;out<=0;square<=0;
        end
    end
endmodule
