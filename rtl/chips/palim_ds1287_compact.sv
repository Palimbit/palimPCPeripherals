// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The DS1287 of palim_ds1287 with its 64 bytes in one block RAM and one 8-bit
// adder and comparator that step through the update cycle. The sources are
// those of palim_ds1287 (DS p. and MC p. below); so are the ports, with one
// addition:
//  - busy: strobes are not taken while it is high. It covers the clock of a
//    tick and the next, the update transfer (30 clocks, once a second) and
//    the clock after each strobe. ad_out holds the addressed byte in every
//    clock with busy low.
// The transfer starts at the same tick; its bytes, UF, AF and the fall of UIP
// come a fixed 29 clocks later, and PF one clock later.
// Months outside 1-12 do not have a defined length.
module palim_ds1287_compact(
    input wire clk,reset,tick32768,
    input wire as_strobe,rd_strobe,wr_strobe,
    input wire [7:0] ad_in,output wire [7:0] ad_out,
    output wire irq,uip,sqw,
    output wire [5:0] address,output wire busy
);
    // 000h-03Fh the bytes; 040h-07Fh constants, address {n,24/12,DM};
    // 100h-1FFh the days of the month, address {DM,leap year,month}.
    (* ramstyle="M9K, no_rw_check" *) reg [7:0] ram[0:511];
    // One word a step: byte address, constant or second byte address, operation.
    (* ramstyle="M9K" *) reg [27:0] rom[0:31];
    localparam [3:0] K59=0,KHOUR=1,K12=2,K7=3,K99=4,K1=5,K4=6,K10=7,K8=8,K25=9;
    // Operation bits.
    localparam integer FIRST=0,WE=1,ONE=2,KEEP=3,HOUR=4,NOON=5,LEAP=6,DAYS=7,ALARM=8,
        SP_EQ=9,SP_LT=10,AU_EQ=11,AU_GE=12,LAST=13,SUNDAY=14;
    function automatic [27:0] step(input [3:0] b,input [6:0] a,input [14:0] operation);
        step={2'b0,b,a,operation};
    endfunction
    function automatic [7:0] k(input [6:0] v,input bin);
        k=bin ? {1'b0,v}:{4'(v/7'd10),4'(v%7'd10)};
    endfunction
    integer i;
    initial begin
        for(i=0;i<512;i=i+1)ram[i]=8'h00;
        ram[13]=8'h80; // register D: VRT set, the rest zero (DS p.13)
        for(i=0;i<4;i=i+1)begin
            ram[64+4*K59+i]=k(59,i[0]);ram[64+4*KHOUR+i]=i[1] ? k(23,i[0]):k(11,i[0]);
            ram[64+4*K12+i]=k(12,i[0]);ram[64+4*K7+i]=8'd7;ram[64+4*K99+i]=k(99,i[0]);
            ram[64+4*K1+i]=8'd1;ram[64+4*K4+i]=8'd4;ram[64+4*K10+i]=k(10,i[0]);
            ram[64+4*K8+i]=8'd8;ram[64+4*K25+i]=k(25,i[0]);
        end
        for(i=0;i<256;i=i+1)begin
            ram[256+i]=k(31,i[7]);
            if(i[4:0]==5'd2)ram[256+i]=i[6] ? k(29,i[7]):k(28,i[7]);
            if(i[4:0]==5'd4||i[4:0]==5'd6||i[4:0]==5'd9||i[4:0]==(i[7]?5'd11:5'h11))ram[256+i]=k(30,i[7]);
        end
        for(i=0;i<32;i=i+1)rom[i]=step(6,{1'b1,K1,2'b0},1<<FIRST);
        // Each step works on the bytes its predecessor addressed.
        rom[1]=step(8,{1'b1,K4,2'b0},1<<SUNDAY);
        rom[2]=step(8,{1'b1,K10,2'b0},1<<SP_EQ);
        rom[3]=step(7,{1'b1,K8,2'b0},1<<AU_EQ);
        rom[4]=step(7,{1'b1,K25,2'b0},1<<SP_LT);
        rom[5]=step(4,{1'b1,K1,2'b0},1<<AU_GE);
        rom[6]=step(0,{1'b1,K59,2'b0},(1<<SP_EQ)|(1<<AU_EQ));
        rom[7]=step(0,7'd0,1<<WE);
        rom[8]=step(2,{1'b1,K59,2'b0},0);
        rom[9]=step(2,7'd0,1<<WE);
        rom[10]=step(4,{1'b1,K12,2'b0},0);
        rom[11]=step(4,{1'b1,KHOUR,2'b0},1<<NOON);
        rom[12]=step(4,7'd0,(1<<WE)|(1<<HOUR));
        rom[13]=step(6,{1'b1,K7,2'b0},0);
        rom[14]=step(6,7'd0,(1<<WE)|(1<<ONE)|(1<<KEEP));
        rom[15]=step(9,7'd0,0);
        rom[16]=step(8,7'd0,1<<LEAP);
        rom[17]=step(7,7'd0,1<<DAYS);
        rom[18]=step(7,7'd0,(1<<WE)|(1<<ONE));
        rom[19]=step(8,{1'b1,K12,2'b0},0);
        rom[20]=step(8,7'd0,(1<<WE)|(1<<ONE));
        rom[21]=step(9,{1'b1,K99,2'b0},0);
        rom[22]=step(9,7'd0,1<<WE);
        rom[23]=step(1,7'd0,0);
        rom[24]=step(3,7'd2,1<<ALARM);
        rom[25]=step(5,7'd4,1<<ALARM);
        rom[26]=step(0,7'd0,1<<ALARM);
        rom[27]=step(0,7'd0,1<<LAST);
    end
    reg [6:0] reg_a;        // DV2-DV0, RS3-RS0 (DS p.11)
    reg [7:0] reg_b;        // SET PIE AIE UIE SQWE DM 24/12 DSE (DS p.12)
    reg pf,af,uf;       // register C flags (DS p.13)
    reg uip_r;
    reg autumn_done;        // October change already made this night
    reg [5:0] index;
    // Countdown chain in crystal cycles: UIP rises at 0, the update transfer
    // is at 8, tBUC = 244 us later (DS p.9, p.10 figure 3); 500 ms from the
    // restart value to the transfer (DS p.11).
    localparam [14:0] RESTART=15'd16392;
    reg [14:0] phase;
    wire run=reg_a[6:4]==3'b010;       // DS p.9, p.11
    wire chain_reset=reg_a[6:5]==2'b11;
    wire set=reg_b[7],binary=reg_b[2],h24=reg_b[1],dse=reg_b[0];
    // Periodic tap: RS n>=3 has a period of 2^(n-1) crystal cycles, 1 and 2
    // those of 8 and 9 (DS p.4 table 1, MC p.13 table 5); PF on its rise.
    wire [15:0] taps={phase[13:1],phase[7:6],1'b0};
    wire tap=taps[reg_a[3:0]] && run;
    reg tap_q,tick_q;
    assign sqw=reg_b[3] && tap;
    wire uip_rise=tick32768 && run && !set && (&phase);
    wire transfer=tick32768 && run && !set && phase==15'd7;
    assign uip=uip_r;
    assign irq=(pf && reg_b[6]) || (af && reg_b[5]) || (uf && reg_b[4]);
    assign address=index;

    // ---- Update transfer.
    reg updating,settle;reg [4:0] pc;reg [27:0] u;
    reg carry,spring,autumn,noon,leap,match;
    reg [7:0] qa,qb;
    // The clock keeps its state through reset; these are the values of configuration.
    initial begin
        reg_a=0;reg_b=0;pf=0;af=0;uf=0;uip_r=0;autumn_done=0;index=0;phase=RESTART;tap_q=0;
        tick_q=0;updating=0;settle=0;pc=0;u=0;carry=0;spring=0;autumn=0;noon=0;leap=0;
        match=0;
    end
    wire bus=!reset && !busy;
    assign busy=tick32768 || tick_q || updating || settle;
    wire [3:0] byte_address=u[25:22];
    wire [6:0] other=u[21:15];
    wire hour12=u[HOUR] && !h24;
    wire equal=qa[6:0]==qb[6:0] && (qa[7]==qb[7] || hour12 || u[NOON]);
    wire not_below=qb>=qa;
    // Time and calendar step (MC p.12 table 3, DS p.7 table 2): count up in
    // the data mode, back to 0 or 1 after the last value. Daylight saving
    // (DS p.12): 1:59:59 AM goes to 3:00:00 AM or stays in the hour once.
    wire up=carry && !(u[HOUR] && (autumn || spring));
    wire nine=up && !binary && qb[3:0]==4'd9;
    wire [7:0] sum=qb+{5'b0,nine,nine || (carry && u[HOUR] && spring),up};
    wire restart=hour12 ? carry && noon && !autumn && !spring:carry && equal && !(u[HOUR] && (autumn || spring));
    wire [7:0] stepped=restart ? {hour12 && qb[7],6'b0,u[ONE] || hour12}:{sum[7]^(hour12 && up && equal),sum[6:0]};
    wire write_bus=bus && wr_strobe && index!=6'd12 && index!=6'd13;
    wire [8:0] address_a=!updating ? {3'b0,index}:u[DAYS] ? {1'b1,binary,leap,1'b0,qb[4:0]}:{2'b0,other[6:2],other[1:0]|{2{other[6]}}&{h24,binary}};
    always @(posedge clk)begin
        // The high-order bit of the seconds byte is read only (MC p.11, DS p.6).
        if(write_bus)ram[address_a]<={ad_in[7] && index!=0,ad_in[6:0]};
        qa<=ram[address_a];
    end
    always @(posedge clk)begin
        if(updating && u[WE])ram[{5'b0,byte_address}]<=stepped;
        qb<=ram[{5'b0,byte_address}];
    end
    assign ad_out=index==6'd10 ? {uip_r,reg_a}:index==6'd11 ? reg_b:index==6'd12 ? {irq,pf,af,uf,4'b0}:qa;
    wire read_c=bus && rd_strobe && index==6'd12;
    wire last=updating && u[LAST];
    always @(posedge clk)begin
        u<=rom[pc];
        tick_q<=tick32768;tap_q<=tap;settle<=updating || (bus && (as_strobe || wr_strobe));
        updating<=(updating && !u[LAST]) || transfer;
        pc<=updating && !u[LAST] ? pc+5'd1:5'd0;
        if(u[FIRST])begin carry<=1;match<=1;end
        if(u[WE] && !u[KEEP])carry<=carry && equal && !(u[HOUR] && (autumn || spring || (!h24 && !qb[7])));
        if(u[SUNDAY])begin spring<=dse && equal;autumn<=dse && equal && !autumn_done;end
        else begin
            spring<=spring && !(u[SP_EQ] && !equal) && !(u[SP_LT] && not_below) && !(u[FIRST]);
            autumn<=autumn && !(u[AU_EQ] && !equal) && !(u[AU_GE] && !not_below) && !(u[FIRST]);
        end
        if(updating && u[HOUR] && carry)autumn_done<=autumn;
        noon<=equal;
        // Leap year: divisible by four; in BCD the units digit is 0, 4 or 8
        // with an even tens digit, or 2 or 6 with an odd one.
        if(u[LEAP])leap<=!qb[0] && qb[1]==(!binary && qb[4]);
        // C0-FF in an alarm byte is a "don't care" (MC p.11, DS p.7).
        if(u[ALARM])match<=match && (equal || qb[7:6]==2'b11);

        if(tick32768)begin
            if(chain_reset)phase<=RESTART;
            else if(run)phase<=phase+15'd1;
        end
        if(uip_rise)uip_r<=1;
        if(last || (tick32768 && chain_reset))uip_r<=0;
        // Reading C clears the flags it returned (DS p.8).
        pf<=(read_c ? 1'b0:pf) | (tick_q && tap && !tap_q);
        af<=(read_c ? 1'b0:af) | (last && match);
        uf<=(read_c ? 1'b0:uf) | last;
        if(bus && as_strobe)index<=ad_in[5:0];
        if(write_bus && index==6'd10)begin
            reg_a<=ad_in[6:0];
            if(ad_in[6:4]==3'b010 && !run)phase<=RESTART;
        end
        if(write_bus && index==6'd11)begin
            // SET going high clears UIE and UIP (DS p.11, p.12).
            reg_b<=(ad_in[7] && !set) ? (ad_in & 8'hef):ad_in;
            if(ad_in[7])uip_r<=0;
            // UIP is 0 only when no transfer comes for 244 us (DS p.11): a SET
            // that ends inside that time shows the transfer to come.
            else if(set)uip_r<=run && phase[14:3]==12'd0;
        end
        // RESET~ low clears PIE, AIE, UIE, SQWE and the flags (DS p.5-6, MC p.10).
        if(reset)begin reg_b<=reg_b & 8'h87;pf<=0;af<=0;uf<=0;end
    end
endmodule
