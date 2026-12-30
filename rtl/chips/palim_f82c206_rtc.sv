// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// OPTi F82C206 real-time clock subsystem: time, calendar and alarm in BCD,
// registers A-D, 114 bytes of CMOS RAM (206 p.38-43), with the register
// model of the 146818A where the 82C206 sheet defers to it (Motorola
// MC146818A data sheet ADI1026R3). docs/f82c206.md lists every reading.
//
// The index register takes XD6-XD0 on the falling edge of AS (as_fall, one
// clk). wr and rd_end are one clk wide at the end of a CPU write or read of
// port 071h; rdata is the byte the read in progress returns. osci is one clk
// per OSCI cycle. pwrgd low or psrst_n low (with TEST low) make the
// subsystem inaccessible; psrst_n low also clears the bits listed on 206
// p.13 and VRT.
//
// The image port (img_*) is not part of the chip: it lets an FPGA host read
// and load all 128 locations with no side effect (register C is not cleared,
// VRT is not set), to keep the CMOS contents across power cycles. img_rdata
// follows img_addr one clk later. cpu_write pulses on every CPU write.
module palim_f82c206_rtc(
    input wire clk,osci,pwrgd,psrst_n,test,
    input wire as_fall,input wire [7:0] xd,
    input wire wr,rd_end,input wire [7:0] wdata,
    output wire [7:0] rdata,
    output wire irq,
    output wire uip,
    input wire [6:0] img_addr,input wire img_we,input wire [7:0] img_wdata,
    output wire [7:0] img_rdata,
    output wire cpu_write
);
    reg [7:0] tb[0:9];                 // seconds ... year
    // User RAM 0Eh-7Fh. Declared from 0: Quartus 21.1 rejects the initial
    // contents of a memory that starts at another index. 00h-0Dh are unused.
    reg [7:0] ram[0:127];
    reg [7:0] ram_q;
    reg [6:0] index;
    reg [6:0] reg_a;                   // DV2-0, RS3-0
    reg set,pie,aie,uie,h24,dse;       // register B (SQWE and DM read 0)
    reg pf,af,uf,vrt;
    reg uip_r,busy;
    reg autumn_done;
    reg [6:0] pre;                     // prescaler for 4.194304 / 1.048576 MHz
    reg [14:0] phase;                  // 32.768 kHz-equivalent divider chain
    reg [7:0] shown_c;                 // register C value of the read in progress
    integer i;

    wire access=pwrgd && (psrst_n || test);
    wire clear=!psrst_n && !test;
    // Divider (206 p.41 table 4-35): 000 4.194304 MHz, 001 1.048576 MHz,
    // 010 32.768 kHz, 11x chain held in reset; 011 and 10x stop the chain.
    wire [2:0] dv=reg_a[6:4];
    wire hf=dv==3'b000 || dv==3'b001;
    wire run=hf || dv==3'b010;
    wire chain_reset=dv[2:1]==2'b11;
    wire [6:0] pre_top=dv==3'b000 ? 7'd127:7'd31;
    wire step=osci && run && (!hf || pre==pre_top);
    wire [14:0] phase_next=phase+15'd1;

    // Periodic rate (table 4-35): with 32.768 kHz RS 1 and 2 give 3.90625 ms
    // and 7.8125 ms, with the high frequency bases 30.517 us and 61.035 us;
    // RS n >= 3 gives 2^(n-1) cycles of the 32.768 kHz chain. PF sets on the
    // rise of the tap bit (period 2^k: bit k-1).
    wire [3:0] rs=reg_a[3:0];
    wire [3:0] k=rs==4'd1 ? (hf ? 4'd0:4'd7):rs==4'd2 ? (hf ? 4'd1:4'd8):rs-4'd1;
    wire [3:0] tap=k-4'd1;
    wire periodic=step && rs!=4'd0 && (k==4'd0 || (!phase[tap] && phase_next[tap]));

    // Update cycle (206 p.40-41, figure 4-8): UIP rises 244 us (8 cycles of
    // 30.5 us) before the update; the update takes about 2 ms with 32.768 kHz
    // (65 cycles, the 1984 us of the 146818A) and 248 us (8 cycles) with the
    // high frequency bases (MC146818A table 6). Bytes 0-9 are not accessible
    // during it. At its end the time advances, the alarm is compared, UF sets
    // and UIP falls. The first update comes 500 ms after the divider leaves
    // reset (MC146818A p.15).
    localparam [14:0] T_UPDATE=15'd8,T_END=15'd73,T_END_HF=15'd16,RESTART=15'd16384;
    wire uip_rise=step && !set && phase_next==15'd0;
    wire up_start=step && !set && uip_r && phase_next==T_UPDATE;
    wire up_end=step && !set && busy && phase_next==(hf ? T_END_HF:T_END);

    // BCD time step (table 4-34); the data mode bit is fixed to BCD (p.42).
    function [7:0] inc(input [7:0] v);
        inc=v[3:0]>=4'd9 ? {v[7:4]+4'd1,4'd0}:v+8'd1;
    endfunction
    function [7:0] bin(input [7:0] v);
        bin={4'd0,v[7:4]}*8'd10+{4'd0,v[3:0]};
    endfunction
    wire [7:0] sec=tb[0],min=tb[2],hr=tb[4],dow=tb[6],dom=tb[7],mon=tb[8],yr=tb[9];
    wire leap=bin(yr)%8'd4==8'd0;
    wire [7:0] mdays=mon==8'h02 ? (leap ? 8'h29:8'h28):
                     (mon==8'h04 || mon==8'h06 || mon==8'h09 || mon==8'h11) ? 8'h30:8'h31;
    wire [6:0] h12=hr[6:0];
    wire [7:0] h12i=inc({1'b0,h12});
    wire c_min=sec==8'h59;
    wire c_hr=c_min && min==8'h59;
    wire c_day=c_hr && (h24 ? hr==8'h23:hr==8'h91);
    wire [7:0] hr_inc=h24 ? (hr==8'h23 ? 8'h00:inc(hr)):
                       h12==7'h11 ? {!hr[7],7'h12}:h12==7'h12 ? {hr[7],7'h01}:{hr[7],h12i[6:0]};
    // Daylight saving (table 4-36 bit 0): first Sunday in April 1:59:59 AM
    // goes to 3:00:00 AM; last Sunday in October the first 1:59:59 AM goes to
    // 1:00:00 AM. Sunday is day 1.
    wire at_159=min==8'h59 && sec==8'h59 && hr==8'h01;
    wire spring=dse && at_159 && dow==8'h01 && mon==8'h04 && dom<=8'h07;
    wire autumn=dse && at_159 && dow==8'h01 && mon==8'h10 && dom>=8'h25 && !autumn_done;
    // The time after this update.
    wire [7:0] nsec=spring || autumn || c_min ? 8'h00:inc(sec);
    wire [7:0] nmin=spring || autumn ? 8'h00:c_min ? (c_hr ? 8'h00:inc(min)):min;
    wire [7:0] nhr=spring ? 8'h03:autumn ? 8'h01:c_hr ? hr_inc:hr;
    function amatch(input [7:0] al,input [7:0] t);
        amatch=al[7:6]==2'b11 || al==t;
    endfunction

    wire tsel=index<=7'd9;
    wire up_busy=busy;
    wire [7:0] reg_c={(pf && pie) || (af && aie) || (uf && uie),pf,af,uf,4'h0};
    reg [7:0] rmux;
    always @* begin
        if(tsel)rmux=tb[index[3:0]];
        else case(index)
            7'h0A: rmux={uip_r,reg_a};
            7'h0B: rmux={set,pie,aie,uie,2'b00,h24,dse};
            7'h0C: rmux=reg_c;
            7'h0D: rmux={vrt,7'h00};
            default: rmux=ram_q;
        endcase
    end
    assign rdata=rmux;
    assign irq=reg_c[7];
    assign uip=uip_r;
    assign cpu_write=wr && access;

    reg [7:0] img_mux;
    always @* begin
        if(img_addr<=7'd9)img_mux=tb[img_addr[3:0]];
        else case(img_addr)
            7'h0A: img_mux={uip_r,reg_a};
            7'h0B: img_mux={set,pie,aie,uie,2'b00,h24,dse};
            7'h0C: img_mux=reg_c;
            7'h0D: img_mux={vrt,7'h00};
            default: img_mux=8'h00;
        endcase
    end
    reg [7:0] img_ram_q,img_reg_q;
    reg img_ram_sel;
    assign img_rdata=img_ram_sel ? img_ram_q:img_reg_q;

    // FPGA start state (the chip's is undefined): time, calendar and RAM
    // zero, divider 010 with RS 0110 (26h), 24-hour mode, VRT set as after a
    // read of register D with a good battery.
    initial begin
        for(i=0;i<10;i=i+1)tb[i]=8'h00;
        for(i=0;i<128;i=i+1)ram[i]=8'h00;
        tb[6]=8'h01;tb[7]=8'h01;tb[8]=8'h01;
        index=0;reg_a=7'h26;set=0;pie=0;aie=0;uie=0;h24=1;dse=0;pf=0;af=0;uf=0;vrt=1;
        uip_r=0;busy=0;autumn_done=0;pre=0;phase=0;shown_c=0;ram_q=0;img_reg_q=0;img_ram_q=0;img_ram_sel=0;
    end

    // User RAM: one write port (CPU or image), a read port for the index and
    // one for the image address.
    wire ram_cpu_we=wr && access && index>=7'd14;
    wire ram_img_we=img_we && img_addr>=7'd14;
    always @(posedge clk) begin
        if(ram_img_we)ram[img_addr]<=img_wdata;
        else if(ram_cpu_we)ram[index]<=wdata;
        ram_q<=ram[index];
        img_ram_q<=ram[img_addr];
    end
    always @(posedge clk) begin
        img_ram_sel<=img_addr>=7'd14;
        img_reg_q<=img_mux;
    end

    always @(posedge clk) begin
        shown_c<=reg_c;
        if(as_fall && access)index<=xd[6:0];
        if(step) begin
            if(hf)pre<=7'd0;
            phase<=phase_next;
        end else if(osci && hf)pre<=pre+7'd1;
        // Divider reset: chain held, no update in progress.
        if(chain_reset) begin phase<=RESTART;pre<=7'd0;uip_r<=1'b0;busy<=1'b0; end
        if(periodic)pf<=1'b1;
        if(uip_rise)uip_r<=1'b1;
        if(up_start)busy<=1'b1;
        if(up_end) begin
            busy<=1'b0;uip_r<=1'b0;uf<=1'b1;
            // Advance one second.
            tb[0]<=nsec;tb[2]<=nmin;tb[4]<=nhr;
            if(autumn)autumn_done<=1'b1;
            if(!spring && !autumn) begin
                if(c_day) begin
                    tb[6]<=dow>=8'h07 ? 8'h01:inc(dow);
                    autumn_done<=1'b0;
                    if(dom>=mdays) begin
                        tb[7]<=8'h01;
                        if(mon>=8'h12) begin tb[8]<=8'h01;tb[9]<=yr>=8'h99 ? 8'h00:inc(yr); end
                        else tb[8]<=inc(mon);
                    end else tb[7]<=inc(dom);
                end
            end
            // Alarm against the new time; C0h-FFh in an alarm byte is a don't
            // care (206 p.40).
            if(amatch(tb[1],nsec) && amatch(tb[3],nmin) && amatch(tb[5],nhr))af<=1'b1;
        end
        if(rd_end && access) begin
            // Reading C clears the flags it returned; reading D sets VRT.
            if(index==7'h0C) begin
                if(shown_c[6] && !periodic)pf<=1'b0;
                if(shown_c[5] && !up_end)af<=1'b0;
                if(shown_c[4] && !up_end)uf<=1'b0;
            end
            if(index==7'h0D)vrt<=1'b1;
        end
        if(wr && access) begin
            case(index)
                7'h0A: reg_a<=wdata[6:0];
                7'h0B: begin
                    set<=wdata[7];pie<=wdata[6];aie<=wdata[5];h24<=wdata[1];dse<=wdata[0];
                    // UIE clears when SET goes high; SET clears UIP and
                    // aborts an update in progress (table 4-35, 4-36).
                    uie<=wdata[4] && !(wdata[7] && !set);
                    if(wdata[7]) begin uip_r<=1'b0;busy<=1'b0; end
                end
                7'h0C,7'h0D: ;
                default: if(tsel && !up_busy)tb[index[3:0]]<=wdata;
            endcase
        end
        if(img_we) begin
            if(img_addr<=7'd9)tb[img_addr[3:0]]<=img_wdata;
            else case(img_addr)
                7'h0A: reg_a<=img_wdata[6:0];
                7'h0B: begin set<=img_wdata[7];pie<=img_wdata[6];aie<=img_wdata[5];uie<=img_wdata[4];
                             h24<=img_wdata[1];dse<=img_wdata[0]; end
                7'h0D: vrt<=img_wdata[7];
                default: ;
            endcase
        end
        if(clear) begin
            // PSRSTB# low: PIE, AIE, UIE and the flags cleared, VRT cleared.
            pie<=1'b0;aie<=1'b0;uie<=1'b0;pf<=1'b0;af<=1'b0;uf<=1'b0;vrt<=1'b0;
        end
    end
endmodule
