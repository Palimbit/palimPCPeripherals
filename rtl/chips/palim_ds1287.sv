// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Dallas DS1287 real-time clock: the MC146818A register set in a module with
// its own lithium cell and 32.768 kHz crystal, 64 bytes of clock, control and
// user RAM. Written from the DS1287 data sheet (page 1), the Maxim DS12887
// data sheet ("DS p." below), which declares the DS12887 identical in form,
// fit and function to the DS1287 apart from 64 extra RAM bytes, and the
// Motorola MC146818A data sheet ADI1026R3 ("MC p." below) for the register
// model. docs/ds1287.md lists every reading.
//
// Bus. The chip latches its address from the multiplexed AD bus with AS and
// moves data with DS/RD or R/W/WR. Here the board hands over each cycle as a
// one-clock strobe with CS~ already applied: as_strobe latches ad_in[5:0] as
// the address (the 64-byte part decodes AD0-AD5), rd_strobe reads the
// addressed byte (ad_out holds it in that clock and the read acts at its
// end), wr_strobe writes ad_in to it. While reset is high (RESET~ low) the
// chip is not accessible (DS p.6) and strobes are ignored.
//
// tick32768 is one clk-wide pulse per cycle of the internal crystal.
// image_address/image_data read any byte without the side effects of a bus
// read (register C is not cleared), for a host save of the battery-backed
// contents. irq is the IRQ~ pin asserted (open drain, active low on the
// pin); sqw is the SQW pin.
module palim_ds1287 #(
    // 1: palim_ds1287_compact, the bytes in block RAM and one adder. Strobes
    // are only taken with busy low, and image_data is the byte at the latched
    // address: image_address must equal address.
    parameter integer COMPACT=0
)(
    input wire clk,reset,tick32768,
    input wire as_strobe,rd_strobe,wr_strobe,
    input wire [7:0] ad_in,output wire [7:0] ad_out,
    input wire [5:0] image_address,output wire [7:0] image_data,
    output wire irq,uip,sqw,
    output wire [5:0] address,
    // COMPACT=1: no strobe is taken in this clock. 0 otherwise.
    output wire busy
);
    generate if(COMPACT!=0)begin:compact
        /* verilator lint_off UNUSEDSIGNAL */
        wire unused=&{1'b0,image_address};
        /* verilator lint_on UNUSEDSIGNAL */
        palim_ds1287_compact chip(.clk(clk),.reset(reset),.tick32768(tick32768),
            .as_strobe(as_strobe),.rd_strobe(rd_strobe),.wr_strobe(wr_strobe),.ad_in(ad_in),.ad_out(ad_out),
            .irq(irq),.uip(uip),.sqw(sqw),.address(address),.busy(busy));
        assign image_data=ad_out;
    end else begin:direct
    assign busy=1'b0;
    // Bytes 0-9 time, calendar and alarm, 14-63 user RAM (MC p.11, DS p.6).
    reg [7:0] ram[0:63];
    reg [6:0] reg_a;          // DV2-DV0, RS3-RS0; UIP is read only (DS p.11)
    reg [7:0] reg_b;          // SET PIE AIE UIE SQWE DM 24/12 DSE (DS p.12)
    reg pf,af,uf;             // register C flags (DS p.13)
    reg uip_r;
    reg autumn_done;          // October change already made this night
    reg [5:0] index;
    // Countdown chain below the 1 Hz stage, in crystal cycles. phase 0 is the
    // rise of UIP; the update transfer follows tBUC = 244 us = 8 cycles later
    // (DS p.9, p.10 figure 3).
    reg [14:0] phase;
    // The next update occurs 500 ms after 010 is written (DS p.11): the
    // transfer at phase 8 comes 16384 cycles after the restart value.
    localparam [14:0] RESTART=15'd16392;
    integer i;
    // As shipped: oscillator off (DS p.9), VRT set (DS p.13). The RAM
    // contents of a new module are not specified; they start at zero.
    initial begin
        for(i=0;i<64;i=i+1)ram[i]=8'h00;
        reg_a=7'h00;reg_b=8'h00;pf=0;af=0;uf=0;uip_r=0;autumn_done=0;index=0;phase=RESTART;
    end
    // 010: oscillator on and chain counting; 11x: oscillator on, chain held
    // in reset; any other pattern: oscillator off (DS p.9, p.11).
    wire run=reg_a[6:4]==3'b010;
    wire chain_reset=reg_a[6:5]==2'b11;
    wire [14:0] phase_next=phase+15'd1;
    wire set=reg_b[7],binary=reg_b[2],h24=reg_b[1],dse=reg_b[0];
    // Periodic tap. RS 0001 and 0010 give 3.90625 ms and 7.8125 ms with the
    // 32.768 kHz time base (DS p.4 table 1, MC p.13 table 5); RS n>=3 gives
    // a period of 2^(n-1) crystal cycles. PF sets tPI/2 away from the rise of
    // UIP (DS p.10 figure 3, MC p.14 figure 15): on the rise of phase bit k-1
    // for a period of 2^k cycles. That bit is also the SQW square wave.
    wire [3:0] rate=reg_a[3:0];
    wire [3:0] tap=rate==4'd1 ? 4'd6:rate==4'd2 ? 4'd7:rate-4'd2;
    wire tap_rise=!phase[tap] && phase_next[tap];
    wire periodic_event=tick32768 && run && rate!=0 && tap_rise;
    assign sqw=reg_b[3] && run && rate!=0 && phase[tap];
    // UIP rises at phase 0 and falls with the transfer at phase 8. SET
    // inhibits the transfer and clears UIP (DS p.11, p.12).
    wire uip_rise=tick32768 && run && !set && phase_next==15'd0;
    wire transfer=tick32768 && run && !set && phase_next==15'd8;
    wire uip_window=tick32768 ? phase_next[14:3]==12'd0:phase[14:3]==12'd0;
    assign uip=uip_r;
    assign irq=(pf && reg_b[6]) || (af && reg_b[5]) || (uf && reg_b[4]);
    assign address=index;

    // Time and calendar step (MC p.12 table 3, DS p.7 table 2), on the raw
    // bytes in the selected data mode. Terminal values are compared in that
    // mode; any other byte counts up.
    function automatic [7:0] k(input [6:0] v,input bin);
        k=bin ? {1'b0,v}:{4'(v/7'd10),4'(v%7'd10)};
    endfunction
    function automatic [7:0] inc(input [7:0] v,input bin);
        inc=(!bin && v[3:0]==4'd9) ? {v[7:4]+4'd1,4'd0}:v+8'd1;
    endfunction
    wire [7:0] sec=ram[0],min=ram[2],hr=ram[4],dow=ram[6],dom=ram[7],mon=ram[8],yr=ram[9];
    wire sec_carry=sec==k(59,binary);
    wire min_carry=sec_carry && min==k(59,binary);
    // Leap year: year divisible by four. In BCD the units digit is 0, 4 or 8
    // with an even tens digit, or 2 or 6 with an odd one.
    wire leap=binary ? yr[1:0]==2'b00:(!yr[0] && yr[1]==yr[4]);
    wire [7:0] last_day=mon==k(2,binary) ? (leap ? k(29,binary):k(28,binary)):
        (mon==k(4,binary) || mon==k(6,binary) || mon==k(9,binary) || mon==k(11,binary)) ? k(30,binary):k(31,binary);
    // Hours: 0-23, or 1-12 with PM in bit 7 (MC p.11-12, DS p.7).
    wire [7:0] h12={1'b0,hr[6:0]};
    wire one_am=hr==k(1,binary);
    // Daylight saving (DS p.12): the first Sunday in April 1:59:59 AM goes to
    // 3:00:00 AM; the last Sunday in October, the first time 1:59:59 AM is
    // reached, it goes to 1:00:00 AM. Sunday is day 1 (DS p.7).
    wire sunday=dow==8'd1;
    wire spring=dse && sunday && mon==k(4,binary) && dom<=k(7,binary) && one_am;
    wire autumn=dse && sunday && mon==k(10,binary) && dom>=k(25,binary) && one_am && !autumn_done;
    wire [7:0] twelve=k(12,binary),h12_up=inc(h12,binary);
    reg [7:0] hr_next;reg day_carry;
    always @* begin
        day_carry=0;hr_next=hr;
        if(min_carry)begin
            if(spring)hr_next=k(3,binary);
            else if(autumn)hr_next=hr;
            else if(h24)begin
                if(hr==k(23,binary))begin hr_next=8'd0;day_carry=1;end
                else hr_next=inc(hr,binary);
            end else begin
                if(h12==k(12,binary))hr_next={hr[7],7'd1};
                else if(h12==k(11,binary))begin hr_next={!hr[7],7'b0}|twelve;day_carry=hr[7];end
                else hr_next={hr[7],7'b0}|h12_up;
            end
        end
    end
    wire month_carry=day_carry && dom==last_day;
    wire year_carry=month_carry && mon==k(12,binary);
    wire [7:0] sec_next=sec_carry ? 8'd0:inc(sec,binary);
    wire [7:0] min_next=min_carry ? 8'd0:sec_carry ? inc(min,binary):min;
    wire [7:0] dow_next=!day_carry ? dow:dow==8'd7 ? 8'd1:inc(dow,binary);
    wire [7:0] dom_next=!day_carry ? dom:month_carry ? 8'd1:inc(dom,binary);
    wire [7:0] mon_next=!month_carry ? mon:year_carry ? 8'd1:inc(mon,binary);
    wire [7:0] yr_next=!year_carry ? yr:yr==k(99,binary) ? 8'd0:inc(yr,binary);
    // The alarm compares the three alarm bytes with the new time; C0-FF is a
    // "don't care" (MC p.11, DS p.7).
    wire alarm=(ram[1][7:6]==2'b11 || ram[1]==sec_next) && (ram[3][7:6]==2'b11 || ram[3]==min_next) &&
        (ram[5][7:6]==2'b11 || ram[5]==hr_next);

    // Register D: VRT set (internal cell good, DS p.13), bits 6-0 zero.
    wire [7:0] reg_c={irq,pf,af,uf,4'b0};
    assign ad_out=index==6'd10 ? {uip_r,reg_a}:index==6'd11 ? reg_b:index==6'd12 ? reg_c:
        index==6'd13 ? 8'h80:ram[index];
    assign image_data=image_address==6'd10 ? {uip_r,reg_a}:image_address==6'd11 ? reg_b:
        image_address==6'd12 ? reg_c:image_address==6'd13 ? 8'h80:ram[image_address];

    wire bus=!reset;
    wire read_c=bus && rd_strobe && index==6'd12;
    always @(posedge clk)begin
        if(tick32768)begin
            if(chain_reset)phase<=RESTART;
            else if(run)phase<=phase_next;
        end
        if(uip_rise)uip_r<=1;
        if(transfer || (tick32768 && chain_reset))uip_r<=0;
        if(transfer)begin
            ram[0]<=sec_next;ram[2]<=min_next;ram[4]<=hr_next;ram[6]<=dow_next;
            ram[7]<=dom_next;ram[8]<=mon_next;ram[9]<=yr_next;
            if(min_carry && autumn)autumn_done<=1;
            else if(hr_next!=hr)autumn_done<=0;
        end
        // Reading C clears the flags it returned; an event in the same clock
        // stays pending (DS p.8).
        pf<=(read_c ? 1'b0:pf) | periodic_event;
        af<=(read_c ? 1'b0:af) | (transfer && alarm);
        uf<=(read_c ? 1'b0:uf) | transfer;
        if(bus && as_strobe)index<=ad_in[5:0];
        if(bus && wr_strobe)case(index)
            // The high-order bit of the seconds byte is read only (MC p.11, DS p.6).
            6'd0:ram[0]<={1'b0,ad_in[6:0]};
            6'd10:begin
                reg_a<=ad_in[6:0];
                if(ad_in[6:4]==3'b010 && !run)phase<=RESTART;
            end
            6'd11:begin
                // SET going high clears UIE and UIP (DS p.11, p.12).
                reg_b<=(ad_in[7] && !set) ? (ad_in & 8'hef):ad_in;
                if(ad_in[7])uip_r<=0;
                // UIP is 0 only when no transfer comes for 244 us (DS p.11): a
                // SET that ends inside that time shows the transfer to come.
                else if(set)uip_r<=run && uip_window;
            end
            6'd12,6'd13:begin end      // read only (DS p.6)
            default:ram[index]<=ad_in;
        endcase
        // RESET~ low clears PIE, AIE, UIE, SQWE and the flags; the clock,
        // calendar and RAM are not affected (DS p.5-6, MC p.10).
        if(reset)begin reg_b<=reg_b & 8'h87;pf<=0;af<=0;uf<=0;end
    end
    end endgenerate
endmodule
