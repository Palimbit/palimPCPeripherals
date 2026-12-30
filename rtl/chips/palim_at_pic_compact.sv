// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The two 8259A of a PC AT (IBM 6280070: master at 20h/21h, slave at
// A0h/A1h with its INT on IR2) as one controller that looks at one input a
// clock. Written from the Intel 8259A data sheet, 231468-003, with the
// readings of palim_pic8259_core (docs/pic8259.md): 8086 mode, cascade, fully
// nested and special fully nested mode, the EOI and rotation commands,
// special mask, poll, edge and level triggered inputs. SP is 1 at the master
// and 0 at the slave.
//
// ISR, IMR, ICW3 and the edge memory of the 16 inputs are in one block RAM, a
// word an input; the rest of both chips in a second one, a word a chip.
//  - A frame of 9 clocks goes through the inputs of one chip in the order of
//    their priority and ends with its INT. Frames alternate, so INT follows an
//    input in at most 28 clocks, twice that through the slave. A low level of
//    one clock on an edge triggered input is enough to arm it again.
//  - An access takes one frame; a write or a poll then waits for the INT of
//    the slave and of the master.
//  - INTA takes the request that INT showed. If that input has gone low
//    since, the chip answers with level 7 and sets no ISR bit.
//  - A poll returns, and sets in service, the request that the chip had at the
//    OCW3 write (p.16: the interrupt is frozen from WR to RD).
// The bus side is a byte access per `access` pulse, answered by done; inta_*
// is the acknowledge of the 286, as in palim_ht101a_pic. Programming that the
// chips refuse (IC4=0, SFNM in a slave, a command before ICW1) leaves them
// uninitialised, without an error output.
module palim_at_pic_compact(
    input wire clk,reset,
    input wire access,writing,slave,address,input wire [7:0] wdata,
    output wire idle,output reg done,output wire [7:0] rdata,
    input wire [15:0] irq,   // irq[2] is ORed with the slave's INT
    output wire intr,input wire inta_strobe,inta_phase,output wire inta_ready,output wire [7:0] vector
);
    (* ramstyle="M9K" *) reg [3:0] inputs[0:15];      // {edge taken, ICW3, IMR, ISR}
    (* ramstyle="M9K" *) reg [3:0][8:0] chips[0:1];
    integer i;
    initial begin for(i=0;i<16;i=i+1)inputs[i]=0;chips[0]=0;chips[1]=0;end
    reg [3:0] q;reg [3:0][8:0] c;
    wire taken=q[3],has_slave=q[2],masked=q[1],in_service=q[0];
    wire [4:0] base=c[0][4:0];
    wire [2:0] id=c[1][4:2];wire [1:0] expected=c[1][1:0];          // ICW2 1, ICW4 2, ICW3 3
    wire ready=c[2][0],auto_eoi=c[2][1],is_slave=c[2][2],nested=c[2][3];
    wire [2:0] lowest=c[3][2:0];
    wire rotate_auto=c[3][3],special_mask=c[3][4],read_isr=c[3][5],poll=c[3][6],level_mode=c[3][7],cascade=c[3][8];

    localparam [1:0] FRAME=0,ACK=1,TAKE=2,FINISH=3;
    reg [1:0] state;
    reg u,u_next;reg [2:0] level,level_next;reg [3:0] k;
    reg op,settle;                   // a frame of an access; of the INT after it
    reg w,a0;reg [7:0] data;
    reg [1:0] found;reg [2:0] winner[0:1];
    reg [1:0] poll_found;reg [2:0] poll_winner[0:1];
    reg acknowledging,cas_drive;
    reg starting;                    // the ICW1 of a reset, slave first
    reg seen,blocked;reg [2:0] best;
    wire frame=state==FRAME,visit=state[0] || (frame && k!=0 && k!=9);
    wire final_=frame && k==4'd8;

    // ---- Accesses.
    wire icw1=op && w && !a0 && data[4];
    wire icw2=op && w && a0 && expected==2'd1,icw3=op && w && a0 && expected==2'd3,icw4=op && w && a0 && expected==2'd2;
    wire ocw1=op && w && a0 && expected==2'd0;
    wire ocw2=op && w && !a0 && data[4:3]==2'b00 && ready,ocw3=op && w && !a0 && data[4:3]==2'b01 && ready;
    wire polled=op && !w && !a0 && poll && ready;
    // These go through the inputs from 0 to 7 with the byte turning round.
    wire turning=op && (w ? icw3 || ocw1:!polled);

    // ---- One input.
    reg [15:0] low;                  // the input has been low since its last turn
    wire [15:0] line={irq[15:3],irq[2] || found[1],irq[1:0]};
    wire request=ready && line[{u,level}] && (level_mode || !taken);
    wire serving=in_service && !(special_mask && masked);
    wire input_slave=has_slave && cascade && !is_slave;
    // In special mask mode the resolver ignores the ISR (82C206, p.32).
    wire hit=!seen && (special_mask || (!blocked && !(serving && !(nested && input_slave)))) && request && !masked;
    // ---- INTA. CAS0-2 are low while the master does not drive them.
    wire addressed=((winner[0] & {3{cas_drive && u}})==id);
    wire valid=found[u] && (inta_phase || request);
    wire mine=is_slave ? addressed:!(cas_drive && !u);
    wire finish=state==FINISH && auto_eoi && found[u];
    wire set=state==ACK ? valid && (inta_phase ? is_slave && addressed:!is_slave):polled && poll_found[u] && level==poll_winner[u];
    wire named=ocw2 && data[6] && level==data[2:0];
    wire ended=ocw2 && data[5] && (data[6] ? named:serving && !blocked);
    wire clear=ended || finish;
    always @(posedge clk)begin
        if(visit)inputs[{u,level}]<=icw1 ? {2'b10|{1'b0,level<3'd3},2'b00}:{
            !ready || set || (taken && !low[{u,level}]),
            icw3 ? data[0]:has_slave,
            ocw1 && ready ? data[0]:masked,
            set || (in_service && !clear)};
        q<=inputs[{u_next,level_next}];
    end
    // ---- Registers of a chip.
    wire role_slave=cascade && !(data[3] ? data[2]:!u);            // in ICW4
    wire bottom=(ended || (named && !data[5])) && data[7] || (finish && rotate_auto);
    always @(posedge clk)begin
        if(final_ && icw2)chips[u][0]<={4'b0,data[7:3]};
        if(final_ && (icw1 || icw2 || icw3 || icw4))
            chips[u][1]<={4'b0,icw1 ? 3'd7:icw3 ? data[3:1]:id,icw1 ? {1'b0,data[0]}:icw2 ? {1'b1,cascade}:icw3 ? 2'd2:2'd0};
        // SFNM only in a cascade master.
        if(final_ && (icw1 || icw4))
            chips[u][2]<=icw1 ? 9'd0:{5'b0,data[4],role_slave,data[1],data[0] && !(data[4] && (role_slave || !cascade))};
        if((final_ && (icw1 || (ocw2 && data[6:5]==2'b00) || ocw3 || polled)) || bottom)
            chips[u][3]<={icw1 ? {!data[1],data[3]}:{cascade,level_mode},
                !icw1 && ((ocw3 && data[2]) || (poll && !polled)),
                !icw1 && (ocw3 && data[1] ? data[0]:read_isr),
                !icw1 && (ocw3 && data[6] ? data[5]:special_mask),
                !icw1 && (ocw2 && data[6:5]==2'b00 ? data[7]:rotate_auto),
                {3{icw1}} | (bottom ? level:lowest)};
        c<=chips[u_next];
    end

    // ---- Sequence.
    assign idle=frame && !op && !settle && !reset;
    wire take=idle && access,acknowledge=idle && !access && inta_strobe;
    wire frame_end=frame && (op ? k==4'd9:k==4'd8);
    always @*begin
        u_next=u;level_next=level+3'd1;
        if(reset)u_next=1;
        else if(take)u_next=slave;
        else if(acknowledge)begin u_next=0;level_next=winner[0];end
        else if(state==TAKE)begin u_next=0;level_next=winner[0];end
        else if(state[0])begin u_next=!u;level_next=winner[1];end
        else if(frame_end)u_next=op ? !starting || !u:!u;
        else if(k==0)level_next=turning ? 3'd0:lowest+3'd1;
    end
    assign intr=found[0] && !acknowledging;
    assign inta_ready=state==TAKE;
    assign vector=data;assign rdata=data;
    always @(posedge clk)begin
        done<=0;u<=u_next;level<=level_next;
        for(i=0;i<16;i=i+1)low[i]<=!line[i] || (low[i] && !(visit && {u,level}==4'(i)));
        if(k==0)begin seen<=0;blocked<=0;best<=3'd7;end
        else if(visit)begin
            if(hit)begin seen<=1;best<=level;end
            if(serving)blocked<=1;
        end
        k<=frame && !frame_end ? k+4'd1:4'd0;
        if(turning && visit)data<={w ? data[0]:!ready || (a0 ? masked:read_isr ? in_service:request),data[7:1]};
        if(polled && final_)data<={poll_found[u],4'b0,poll_winner[u] & {3{poll_found[u]}}};
        if(final_ && ocw3 && data[2])begin poll_found[u]<=found[u];poll_winner[u]<=winner[u];end
        case(state)
        FRAME:begin
            if(frame_end)begin
                if(op)begin
                    op<=starting && u;settle<=(w || polled) && !starting;done<=!(w || polled);
                    if(!u)starting<=0;
                    // The poll acknowledges: INT falls before it shows a request
                    // that still waits, so the master sees its edge.
                    if(polled && poll_found[u])found[u]<=0;
                end
                else if(!acknowledging)begin
                    found[u]<=seen || hit;winner[u]<=hit ? level:best;
                    if(!u)begin settle<=0;done<=settle;end
                end
            end
            if(take)begin op<=1;w<=writing;a0<=address;data<=wdata;k<=0;acknowledging<=0;end
            else if(acknowledge)begin state<=ACK;k<=0;data<=8'hff;end
        end
        ACK:begin
            if(!inta_phase)begin
                found[u]<=valid;if(!valid)winner[u]<=3'd7;
                if(!u)cas_drive<=valid && input_slave;
            end else begin
                if(is_slave && !addressed)found[u]<=0;
                if(ready && mine)data<=data & {base,winner[u]};
            end
            if(u)begin state<=TAKE;acknowledging<=1;end
        end
        TAKE:if(inta_strobe)begin if(inta_phase)state<=FINISH;else begin state<=FRAME;k<=0;end end
        default:if(u)begin state<=FRAME;found<=0;acknowledging<=0;cas_drive<=0;end
        endcase
        if(reset)begin
            // Reset is an ICW1 without ICW4 for both chips.
            state<=FRAME;k<=0;op<=1;w<=1;a0<=0;data<=8'h10;starting<=1;settle<=0;done<=0;
            found<=0;acknowledging<=0;cas_drive<=0;
        end
    end
endmodule
