// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// OPTi F82C206 Integrated Peripheral Controller: two 8237-compatible DMA
// controllers (DMA8 channels 0-3, DMA16 channels 4-7, internally cascaded),
// the 74LS612-compatible DMA page registers, two cascaded 8259A-compatible
// interrupt controllers, an 8254-compatible counter/timer, a 146818A-
// compatible real-time clock with 114 bytes of CMOS RAM, and the
// configuration register at 022h/023h (wait states and DMA clock). Written
// from the OPTi 82C206 data sheet 912-3000-026, revision 0.1 ("206 p.",
// printed pages), with the Intel 8237A, 8259A, 8254 and Motorola MC146818A
// data sheets where it defers to them. docs/f82c206.md lists every reading.
//
// One clock: every pin is sampled and every register changes on the rising
// edge of clk. The chip's clocks arrive as clock enables: sysclk_ce (one clk
// per SYSCLK period, the DMA and wait-state clock), tmrclk_ce (one per TMRCLK
// pulse) and osci_ce (one per OSCI cycle). Bidirectional pins are split into
// input, output and output enable. Active-low pins carry the _n suffix.
//
// CPU cycles: the decoder of 206 p.15 table 4-1 (ACK# high, XA9-XA8 = 00).
// A write acts at the rising edge of XIOW# with the data and address seen in
// the last clk it was low; a read drives XD while XIOR# is low and its side
// effects (byte pointer, register C, status) act at the rising edge of
// XIOR#. DMA registers are only reachable while HLDA is low (program mode,
// 206 p.18). The RTC index register is loaded from XD6-XD0 on the falling
// edge of AS. INTA cycles: the first falling edge of INTA# resolves the
// priority, the second drives the vector on XD while INTA# is low.
//
// The img_* port and cmos_write are not chip pins: they let an FPGA host
// save and load the 128 RTC/CMOS locations (see palim_f82c206_rtc).
module palim_f82c206(
    input wire clk,
    input wire reset,                   // RESET pin, active high
    input wire sysclk_ce,tmrclk_ce,osci_ce,
    input wire pwrgd,psrst_n,test,
    input wire ack_n,                   // ACK#/MSE: high enables the decoder
    // X bus
    input wire [9:0] xa_i,
    output wire [8:0] xa_o,output wire [8:0] xa_oe,
    input wire [7:0] xd_i,
    output wire [7:0] xd_o,output wire xd_oe,
    input wire xior_n_i,xiow_n_i,
    output wire xior_n_o,xiow_n_o,output wire xcmd_oe,
    output wire dmamemr_n,dmamemw_n,output wire dmamem_oe,
    // DMA
    output wire hrq,input wire hlda,
    input wire [7:0] dreq,              // DREQ0-3, DREQ5-7 (bit 4 unused)
    output wire [7:0] dack_n,           // DACK0#-3#, DACK5#-7# (bit 4 high)
    output wire tc,
    output wire adstb8,adstb16,aen8_n,aen16_n,
    output wire [23:17] a_o,output wire a_oe,
    output wire xa16_o,output wire xa16_oe,
    input wire iochrdy_i,
    output wire iochrdy_oe,             // IOCHRDY driven low (open drain)
    // interrupts
    input wire [15:0] irq,              // IRQ1, IRQ3-7, IRQ9-15 used
    input wire inta_n,
    output wire intr,
    // counter/timer
    input wire gate2,
    output wire out1,out2,
    // real-time clock
    input wire as,
    // CMOS image port (FPGA only)
    input wire [6:0] img_addr,input wire img_we,input wire [7:0] img_wdata,
    output wire [7:0] img_rdata,
    output wire cmos_write
);
    // ---------------------------------------------------------------
    // CPU bus cycles
    wire dma_drives;                    // the chip owns XIOR#/XIOW#
    wire cpu_ok=ack_n && !dma_drives;
    wire rd_low=!xior_n_i && cpu_ok;
    wire wr_low=!xiow_n_i && cpu_ok;
    reg rd_q,wr_q;
    reg [9:0] a_q;
    reg [7:0] d_q;
    initial begin rd_q=0;wr_q=0;a_q=0;d_q=0; end
    always @(posedge clk) begin
        rd_q<=rd_low;wr_q<=wr_low;
        if(rd_low || wr_low)a_q<=xa_i;
        if(wr_low)d_q<=xd_i;
    end
    wire rd_end=rd_q && !rd_low;
    wire wr_end=wr_q && !wr_low;

    // Top level decoder (206 p.15 table 4-1).
    function [3:0] decode(input [9:0] x);
        if(x[9:8]!=2'b00)decode=4'd0;
        else if(x[7:4]==4'h0)decode=4'd1;                     // 000-00F DMA8
        else if(x[7:1]==7'b0010000)decode=4'd2;               // 020-021 INTC1
        else if(x[7:1]==7'b0010001)decode=4'd3;               // 022-023 CONFIG
        else if(x[7:2]==6'b010000)decode=4'd4;                // 040-043 CTC
        else if(x[7:0]==8'h71)decode=4'd5;                    // 071 RTC
        else if(x[7:4]==4'h8)decode=4'd6;                     // 080-08F DMAPAGE
        else if(x[7:1]==7'b1010000)decode=4'd7;               // 0A0-0A1 INTC2
        else if(x[7:5]==3'b110)decode=4'd8;                   // 0C0-0DF DMA16
        else decode=4'd0;
    endfunction
    wire [3:0] dsel=decode(xa_i);       // address of the read in progress
    wire [3:0] esel=decode(a_q);        // address of the cycle that ends
    wire dma_reg_ok=!hlda;
    wire w_dma8 =wr_end && esel==4'd1 && dma_reg_ok;
    wire w_intc1=wr_end && esel==4'd2;
    wire w_cfg  =wr_end && esel==4'd3;
    wire w_ctc  =wr_end && esel==4'd4;
    wire w_rtc  =wr_end && esel==4'd5;
    wire w_page =wr_end && esel==4'd6;
    wire w_intc2=wr_end && esel==4'd7;
    wire w_dma16=wr_end && esel==4'd8 && dma_reg_ok;
    wire r_dma8 =rd_end && esel==4'd1 && dma_reg_ok;
    wire r_intc1=rd_end && esel==4'd2;
    wire r_ctc  =rd_end && esel==4'd4;
    wire r_rtc  =rd_end && esel==4'd5;
    wire r_intc2=rd_end && esel==4'd7;
    wire r_dma16=rd_end && esel==4'd8 && dma_reg_ok;

    // ---------------------------------------------------------------
    // Configuration register: index at 022h, data at 023h, index 01h
    // (206 p.15-16 table 4-2). Reset: 4 CPU waits, 1 wait for 8- and 16-bit
    // DMA, normal DMAMEMR#, DMA clock SYSCLK/2.
    reg [7:0] cfg_index,cfg;
    initial begin cfg_index=0;cfg=8'hC0; end
    always @(posedge clk)
        if(reset) begin cfg_index<=8'h00;cfg<=8'hC0; end
        else if(w_cfg) begin
            if(!a_q[0])cfg_index<=d_q;
            else if(cfg_index==8'h01)cfg<=d_q;
        end
    wire cfg_read=!xa_i[0] ? 1'b0:cfg_index==8'h01;

    // CPU access wait states: IOCHRDY low for 1-4 SYSCLK cycles from the
    // start of an access to any internal register (206 p.9, p.15).
    reg [2:0] cpu_wait;
    reg acc_q;
    wire acc=(rd_low || wr_low) && dsel!=4'd0;
    initial begin cpu_wait=0;acc_q=0; end
    always @(posedge clk) begin
        acc_q<=acc;
        if(reset)cpu_wait<=3'd0;
        else if(acc && !acc_q)cpu_wait<={1'b0,cfg[7:6]}+3'd1;
        else if(sysclk_ce && cpu_wait!=3'd0)cpu_wait<=cpu_wait-3'd1;
    end
    assign iochrdy_oe=cpu_wait!=3'd0;

    // DMA clock: SYSCLK/2 when bit 0 is 0, SYSCLK when 1 (206 p.16).
    reg half;
    initial half=0;
    always @(posedge clk) if(sysclk_ce)half<=!half;
    wire dce=sysclk_ce && (cfg[0] || half);

    // ---------------------------------------------------------------
    // DMA controllers
    wire [7:0] dma8_rdata,dma16_rdata;
    wire dma8_hrq,dma8_owner,dma16_owner;
    wire [3:0] dma8_dack,dma16_dack;
    wire [1:0] dma8_ch,dma16_ch;
    wire [15:0] dma8_addr,dma16_addr;
    wire dma8_adstb,dma8_aen,dma8_ior,dma8_iow,dma8_memr,dma8_memw,dma8_tc;
    wire dma16_adstb,dma16_aen,dma16_ior,dma16_iow,dma16_memr,dma16_memw,dma16_tc;
    palim_f82c206_dmac dma8(.clk(clk),.reset(reset),.dce(dce),
        .wr(w_dma8),.a(a_q[3:0]),.wdata(d_q),.rd_end(r_dma8),.rd_a(rd_end ? a_q[3:0]:xa_i[3:0]),.rdata(dma8_rdata),
        .dreq(dreq[3:0]),.hrq(dma8_hrq),.hlda(dma16_dack[0]),.dack(dma8_dack),
        .ready(iochrdy_i),.waits(cfg[3:2]),.owner(dma8_owner),.ch(dma8_ch),.address(dma8_addr),
        .adstb(dma8_adstb),.aen(dma8_aen),.ior(dma8_ior),.iow(dma8_iow),.memr(dma8_memr),.memw(dma8_memw),.tc(dma8_tc));
    // DMA16: XA4-XA1 select the register, XA0 is ignored (206 p.18).
    palim_f82c206_dmac dma16(.clk(clk),.reset(reset),.dce(dce),
        .wr(w_dma16),.a(a_q[4:1]),.wdata(d_q),.rd_end(r_dma16),.rd_a(rd_end ? a_q[4:1]:xa_i[4:1]),.rdata(dma16_rdata),
        .dreq({dreq[7:5],dma8_hrq}),.hrq(hrq),.hlda(hlda),.dack(dma16_dack),
        .ready(iochrdy_i),.waits(cfg[5:4]),.owner(dma16_owner),.ch(dma16_ch),.address(dma16_addr),
        .adstb(dma16_adstb),.aen(dma16_aen),.ior(dma16_ior),.iow(dma16_iow),.memr(dma16_memr),.memw(dma16_memw),.tc(dma16_tc));
    // DACK pins are active low and cannot be changed (206 p.11).
    assign dack_n={~dma16_dack[3:1],1'b1,~dma8_dack};
    assign dma_drives=dma8_owner || dma16_owner;
    assign xcmd_oe=dma_drives;
    assign dmamem_oe=dma_drives;
    assign xior_n_o=!(dma8_ior || dma16_ior);
    assign xiow_n_o=!(dma8_iow || dma16_iow);
    assign dmamemr_n=!(dma8_memr || dma16_memr);
    assign dmamemw_n=!(dma8_memw || dma16_memw);
    assign tc=dma8_tc || dma16_tc;
    assign adstb8=dma8_adstb && dma8_owner;
    assign adstb16=dma16_adstb && dma16_owner;
    assign aen8_n=!dma8_aen;
    assign aen16_n=!dma16_aen;

    // ---------------------------------------------------------------
    // DMA page registers 080h-08Fh (206 p.21 table 4-5). DMA8 places A7-A0
    // on XA7-XA0, A15-A8 on XD for ADSTB8 and the page on A23-A16 (A16 on
    // XA16). DMA16 places A8-A1 on XA8-XA1, A16-A9 on XD for ADSTB16 and page
    // bits 7-1 on A23-A17; XA0 and XA16 stay off (206 p.21).
    reg [7:0] page[0:15];
    integer pi;
    initial for(pi=0;pi<16;pi=pi+1)page[pi]=8'h00;
    always @(posedge clk) if(w_page)page[a_q[3:0]]<=d_q;
    function [3:0] page8(input [1:0] c);
        case(c) 2'd0:page8=4'h7; 2'd1:page8=4'h3; 2'd2:page8=4'h1; default:page8=4'h2; endcase
    endfunction
    function [3:0] page16(input [1:0] c);
        case(c) 2'd1:page16=4'hB; 2'd2:page16=4'h9; default:page16=4'hA; endcase
    endfunction
    wire [7:0] pg=dma8_owner ? page[page8(dma8_ch)]:page[page16(dma16_ch)];
    assign a_o=pg[7:1];
    assign a_oe=dma_drives;
    assign xa16_o=pg[0];
    assign xa16_oe=dma8_owner;
    assign xa_o=dma8_owner ? {1'b0,dma8_addr[7:0]}:{dma16_addr[7:0],1'b0};
    assign xa_oe=dma8_owner ? 9'h0FF:dma16_owner ? 9'h1FE:9'h000;
    wire [7:0] dma_xd=dma8_owner ? dma8_addr[15:8]:dma16_addr[15:8];

    // ---------------------------------------------------------------
    // Counter/timer
    wire out0;
    wire [7:0] ctc_rdata;
    palim_f82c206_ctc ctc(.clk(clk),.reset(reset),.tick(tmrclk_ce),.gate2(gate2),
        .wr(w_ctc),.rd_end(r_ctc),.a(rd_end ? a_q[1:0]:w_ctc ? a_q[1:0]:xa_i[1:0]),.wdata(d_q),
        .rdata(ctc_rdata),.out0(out0),.out1(out1),.out2(out2));

    // ---------------------------------------------------------------
    // Real-time clock
    reg as_q;
    initial as_q=0;
    always @(posedge clk) as_q<=as;
    wire rtc_irq;
    wire [7:0] rtc_rdata;
    wire rtc_uip;
    palim_f82c206_rtc rtc(.clk(clk),.osci(osci_ce),.pwrgd(pwrgd),.psrst_n(psrst_n),.test(test),
        .as_fall(as_q && !as),.xd(xd_i),.wr(w_rtc),.rd_end(r_rtc),.wdata(d_q),.rdata(rtc_rdata),
        .irq(rtc_irq),.uip(rtc_uip),.img_addr(img_addr),.img_we(img_we),.img_wdata(img_wdata),
        .img_rdata(img_rdata),.cpu_write(cmos_write));

    // ---------------------------------------------------------------
    // Interrupt controllers (206 p.25-26 table 4-13)
    reg inta_q,inta_phase,inta2;
    initial begin inta_q=0;inta_phase=0;inta2=0; end
    wire inta_low=!inta_n;
    wire inta_fall=inta_low && !inta_q;
    wire inta1=inta_fall && !inta_phase;
    wire inta2_end=inta2 && !inta_low;
    always @(posedge clk) begin
        inta_q<=inta_low;
        if(reset) begin inta_phase<=1'b0;inta2<=1'b0; end
        else if(inta_fall) begin
            if(!inta_phase)inta_phase<=1'b1;
            else begin inta2<=1'b1;inta_phase<=1'b0; end
        end else if(inta2_end)inta2<=1'b0;
    end
    wire int2,cas_v;
    wire [2:0] cas;
    wire [7:0] intc1_rdata,intc2_rdata,vec1,vec2;
    wire vd1,vd2;
    wire [7:0] ir1={irq[7:3],int2,irq[1],out0};
    wire [7:0] ir2={irq[15:9],rtc_irq};
    palim_f82c206_intc #(.MASTER(1)) intc1(.clk(clk),.reset(reset),.ir(ir1),
        .wr(w_intc1),.a0(a_q[0]),.wdata(d_q),.rd_end(r_intc1),.rd_a0(rd_end ? a_q[0]:xa_i[0]),.rdata(intc1_rdata),
        .inta1(inta1),.inta2_end(inta2_end),.cas_valid(1'b0),.cas(3'd0),
        .cas_out_valid(cas_v),.cas_out(cas),.int_out(intr),.vector(vec1),.vector_drive(vd1));
    /* verilator lint_off PINCONNECTEMPTY */
    palim_f82c206_intc #(.MASTER(0)) intc2(.clk(clk),.reset(reset),.ir(ir2),
        .wr(w_intc2),.a0(a_q[0]),.wdata(d_q),.rd_end(r_intc2),.rd_a0(rd_end ? a_q[0]:xa_i[0]),.rdata(intc2_rdata),
        .inta1(inta1),.inta2_end(inta2_end),.cas_valid(cas_v),.cas(cas),
        .cas_out_valid(),.cas_out(),.int_out(int2),.vector(vec2),.vector_drive(vd2));
    /* verilator lint_on PINCONNECTEMPTY */

    // IRQ0, IRQ2 and IRQ8 are internal (OUT0, the cascade, the RTC), DREQ4 is
    // the internal cascade; the early DMAMEMR# bit and UIP are not used here.
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused=&{1'b0,irq[0],irq[2],irq[8],dreq[4],cfg[1],rtc_uip};
    /* verilator lint_on UNUSEDSIGNAL */

    // ---------------------------------------------------------------
    // XD output
    reg [7:0] rmux;
    always @* begin
        case(dsel)
            4'd1: rmux=dma8_rdata;
            4'd2: rmux=intc1_rdata;
            4'd3: rmux=cfg;
            4'd4: rmux=ctc_rdata;
            4'd5: rmux=rtc_rdata;
            4'd6: rmux=page[xa_i[3:0]];
            4'd7: rmux=intc2_rdata;
            default: rmux=dma16_rdata;
        endcase
    end
    wire rtc_access=pwrgd && (psrst_n || test);
    wire reg_read=rd_low && dsel!=4'd0 && (dsel==4'd3 ? cfg_read:1'b1) && (dsel!=4'd5 || rtc_access) &&
                  ((dsel!=4'd1 && dsel!=4'd8) || dma_reg_ok);
    wire vec_out=inta2 && inta_low && (vd1 || vd2);
    wire addr_out=adstb8 || adstb16;
    assign xd_o=addr_out ? dma_xd:vec_out ? (vd1 ? vec1:vec2):rmux;
    assign xd_oe=reg_read || vec_out || addr_out;
endmodule
